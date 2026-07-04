# Recording Foundation Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build the analysis-grade telemetry recording foundation for LapCoach AI — quality-filtered GPS, 100 Hz CoreMotion, start/finish line-crossing lap timing, a monotonic session clock, a per-session binary telemetry file, and crash recovery — so every later sub-project (track visualization, sector/corner analysis, coaching, video) is computable from stored data alone. Sub-project 1 of 5.

**Architecture:** The recording logic currently tangled inside `SessionViewModel` is split into focused, independently testable units. Hardware sources (`LocationService`, `MotionService`) feed a monotonic `ClockSync` and a pure `LapTimingEngine`; a `RecordingCoordinator` wires them to a `TelemetryWriter` (append-only binary `.lct` file) and a `SessionStore` (`@ModelActor` SwiftData row writer); `SessionRecoveryService` rebuilds laps from a persisted file after a crash. `SessionViewModel` slims to a presentation facade that conforms to `RecordingCoordinatorDelegate`, so existing SwiftUI views keep binding to the same surface. Two stores are used deliberately: SwiftData for small queryable summaries, a per-session binary file for the high-rate sample streams.

**Tech Stack:** Swift 5 / SwiftUI / SwiftData, CoreLocation, CoreMotion, Compression (lzfse). iOS 26 deployment target. Unit tests in Swift Testing. Design spec: `docs/superpowers/specs/2026-07-03-recording-foundation-design.md`.

## Global Constraints

- **Platform:** iOS 26.0 deployment target; Swift 5; bundle id `MesanTechnologies.lapCoachAi`; work on branch `merge-resolve`.
- **Unit tests use Swift Testing** (`import Testing`, `@Test`, `@Suite`, `#expect`, `#require`, `@testable import lapCoachAi`). UI tests remain XCTest. Do not add XCTestCase unit tests.
- **File membership is automatic:** the project uses `PBXFileSystemSynchronizedRootGroup` (objectVersion 77). Any file under `lapCoachAi/` joins the app target and any file under `lapCoachAiTests/` joins the test target. Never edit `project.pbxproj` to add a file.
- **Local-only app:** no Firestore or cloud sync anywhere. `userId` is populated on sessions solely so per-account queries are correct on a shared device — not as a sync affordance.
- **SwiftData changes are additive** (optional or defaulted properties only) so lightweight migration is automatic. Verify against a copy of a real on-device store before shipping; `PersistenceController` must back up and recreate the store rather than `fatalError` on a failed load.
- **One monotonic session clock:** session time derives from `ProcessInfo.systemUptime`, never a wall-clock timer. GPS wall timestamps are mapped onto it; `CMDeviceMotion` timestamps are already in the uptime domain.
- **Telemetry is stored raw** per spec §5.2: GPS ~1 Hz (52-byte records), 100 Hz motion (24-byte int16-quantized records, lzfse-compressed), plus event / reanchor / quality chunks, a CRC per chunk, little-endian, in `Application Support/Telemetry/<sessionUUID>.lct`.
- **Frozen cross-unit interfaces:** the value types (Task 3), `ClockSync` (Task 6), `LapTimingEngine` + `GateLine` + `LapCrossing` (Task 7), `TelemetryWriter` / `TelemetryReader` (Tasks 4–5), `SessionStore` (Task 11), `RecordingCoordinator` + `RecordingCoordinatorDelegate` (Task 12), and the SwiftData additions (Task 2) are the contract between tasks — their signatures must match verbatim wherever another task references them.
- **Precision is coaching-grade** (~0.1–0.2 s lap-to-lap on iPhone GPS); the UI states this plainly. No transponder-grade claims.
- **TDD and frequent commits:** each task ends with a passing test (or a lint/build check for pure config/UI tasks) and exactly one commit, and every task leaves the app compiling. Build check: `xcodebuild build -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17'`.

---

### Task 1: Project config & permissions (background location, motion usage, privacy manifest)

**Files:**
- Modify: `lapCoachAi/Info.plist` (change `UIBackgroundModes` value `"Location"` → `"location"`; add `NSMotionUsageDescription`)
- Create: `lapCoachAi/PrivacyInfo.xcprivacy` (declare `NSPrivacyAccessedAPICategorySystemBootTime`, reason `35F9.1`; auto-added to the app target by the file-system-synchronized group — no `project.pbxproj` edit)
- Test: none — this is build config; verified with `plutil -lint` on each plist (Steps 2, 4) and a clean build (Step 5)

**Interfaces:**
- Consumes: nothing (no Frozen Interface types; pure project configuration).
- Produces (facts later tasks depend on):
  - `Info.plist` `UIBackgroundModes = ["location"]` — lets `LocationService.start(clock:)` (Task 9) set `allowsBackgroundLocationUpdates = true` without `NSInvalidArgumentException` (spec §7).
  - `Info.plist` `NSMotionUsageDescription` — required for `MotionService.start(clock:)` (Task 10) `CMMotionManager.startDeviceMotionUpdates` (spec §10).
  - `PrivacyInfo.xcprivacy` declaring `NSPrivacyAccessedAPICategorySystemBootTime` (reason `35F9.1`) — required because `ClockSync` (Task 6) reads `ProcessInfo.systemUptime`; without it App Store Connect rejects the upload with ITMS-91053 (spec §10).

- [ ] **Step 1: Fix the background mode value and add the motion usage string in `Info.plist`**

Replace the entire contents of `lapCoachAi/Info.plist` with:
```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>UIBackgroundModes</key>
	<array>
		<string>location</string>
	</array>
	<key>NSMotionUsageDescription</key>
	<string>LapCoachAI uses motion data to measure braking and cornering forces during your karting sessions.</string>
</dict>
</plist>
```

- [ ] **Step 2: Lint the edited `Info.plist`**

Run: `plutil -lint /Users/hassan/Developer/lapCoachAi/lapCoachAi/Info.plist`
Expected: PASS — prints `/Users/hassan/Developer/lapCoachAi/lapCoachAi/Info.plist: OK`

- [ ] **Step 3: Create the privacy manifest `PrivacyInfo.xcprivacy`**

Create `lapCoachAi/PrivacyInfo.xcprivacy` (placed under `lapCoachAi/`, so the `PBXFileSystemSynchronizedRootGroup` auto-bundles it into the app target — do NOT touch `project.pbxproj`):
```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>NSPrivacyTracking</key>
	<false/>
	<key>NSPrivacyTrackingDomains</key>
	<array/>
	<key>NSPrivacyCollectedDataTypes</key>
	<array/>
	<key>NSPrivacyAccessedAPITypes</key>
	<array>
		<dict>
			<key>NSPrivacyAccessedAPIType</key>
			<string>NSPrivacyAccessedAPICategorySystemBootTime</string>
			<key>NSPrivacyAccessedAPITypeReasons</key>
			<array>
				<string>35F9.1</string>
			</array>
		</dict>
	</array>
</dict>
</plist>
```

- [ ] **Step 4: Lint the privacy manifest**

Run: `plutil -lint /Users/hassan/Developer/lapCoachAi/lapCoachAi/PrivacyInfo.xcprivacy`
Expected: PASS — prints `/Users/hassan/Developer/lapCoachAi/lapCoachAi/PrivacyInfo.xcprivacy: OK`

- [ ] **Step 5: Verify the app still builds with the changed plist and new manifest**

Run: `xcodebuild build -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17'`
Expected: PASS — build terminates with `** BUILD SUCCEEDED **` (the merged `Info.plist` remains valid and the `.xcprivacy` is picked up as a bundle resource).

- [ ] **Step 6: Commit**
```bash
git add lapCoachAi/Info.plist lapCoachAi/PrivacyInfo.xcprivacy && git commit -m "feat(recording): correct background location mode, add motion + boot-time privacy declarations"
```

### Task 2: SwiftData schema evolution + PersistenceController hardening

**Files:**
- Modify: `lapCoachAi/Models/LapSession.swift` (add `telemetryFileName`, `trackId`, `anchorWallEpoch`, `anchorUptime`, `state`, `schemaVersion`, `worstThermalState`; extend `init` with defaulted params so existing call sites compile)
- Modify: `lapCoachAi/Models/LapData.swift` (add `id`, `startT`, `endT`, `isComplete`, `isOutLap`; extend `init` with defaulted params; the legacy `Track` struct + `sampleTracks` are intentionally retained here — `RecordSessionView` still uses them; their removal is a later task)
- Create: `lapCoachAi/Models/TrackModels.swift` (`@Model TrackModel` + `@Model TrackGate` with cascade relationship)
- Modify: `lapCoachAi/Utilities/Persistence.swift` (add `TrackModel.self` + `TrackGate.self` to BOTH `Schema([...])` lists; replace the container-init `fatalError` with backup-and-recreate that retries once)
- Test: `lapCoachAiTests/LapDataSchemaTests.swift`, `lapCoachAiTests/TrackModelTests.swift`

**Interfaces:**
- Consumes: SwiftData only (`@Model`, `@Relationship(deleteRule: .cascade)`, `Schema`, `ModelContainer`, `ModelConfiguration`, `ModelContext`, `FetchDescriptor`). No cross-task types — this is the base schema layer.
- Produces (relied on by later tasks, verbatim from the Frozen Interfaces §"SwiftData additions (Task 2)"):
  - `LapSession` + `telemetryFileName: String?`, `trackId: UUID?`, `anchorWallEpoch: Double?`, `anchorUptime: Double?`, `state: String = "complete"`, `schemaVersion: Int = 2`, `worstThermalState: Int?` — written by `SessionStore.beginSession/finalizeSession` (Task 11) and `RecordingCoordinator` (Task 12).
  - `LapData` + `id: UUID = UUID()`, `startT: Double?`, `endT: Double?`, `isComplete: Bool = true`, `isOutLap: Bool = false` — written by `SessionStore.appendLap` (Task 11); `startT`/`endT` are the `.lct` slice join keys read by `TelemetryReader` (Task 5).
  - `TrackModel` (`id, name, createdAt, userId, legacyStartLat?, legacyStartLon?, gates: [TrackGate]`) and `TrackGate` (`id, track?, kind, orderIndex, aLat, aLon, bLat, bLon, expectedBearing, needsCalibration`) `@Model` types — managed by `TrackStore` (Task 8).
  - `PersistenceController.shared.container: ModelContainer` — now migration-crash-safe (backup-and-recreate); the container every `@ModelActor`/`@Query` opens.

- [ ] **Step 1: Write the failing test for the new `LapSession`/`LapData` row fields**

Create `lapCoachAiTests/LapDataSchemaTests.swift`:
```swift
//
//  LapDataSchemaTests.swift
//  lapCoachAiTests
//
//  V2 additive fields on LapSession and LapData round-trip through SwiftData.
//

import Testing
import Foundation
import SwiftData
@testable import lapCoachAi

@Suite("V2 row fields")
struct LapDataSchemaTests {

    /// Fresh in-memory context over the two row models under test.
    private func makeContext() throws -> ModelContext {
        let schema = Schema([LapSession.self, LapData.self])
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: schema, configurations: [config])
        return ModelContext(container)
    }

    @Test("LapSession persists and reloads its new V2 fields")
    func lapSessionNewFieldsRoundTrip() throws {
        let context = try makeContext()

        let sessionId = UUID()
        let trackId = UUID()
        let session = LapSession(
            id: sessionId,
            trackName: "Round-Trip Circuit",
            date: Date(timeIntervalSince1970: 1_000_000),
            totalLaps: 2,
            bestLapTime: 44.10,
            userId: "user-123",
            telemetryFileName: "\(sessionId).lct",
            trackId: trackId,
            anchorWallEpoch: 1_720_000_000.5,
            anchorUptime: 12_345.678,
            state: "recording",
            schemaVersion: 2,
            worstThermalState: 3
        )
        context.insert(session)
        try context.save()

        let rows = try context.fetch(FetchDescriptor<LapSession>())
        let row = try #require(rows.first)
        #expect(row.id == sessionId)
        #expect(row.telemetryFileName == "\(sessionId).lct")
        #expect(row.trackId == trackId)
        #expect(row.anchorWallEpoch == 1_720_000_000.5)
        #expect(row.anchorUptime == 12_345.678)
        #expect(row.state == "recording")
        #expect(row.schemaVersion == 2)
        #expect(row.worstThermalState == 3)
    }

    @Test("LapData persists and reloads its new V2 fields")
    func lapDataNewFieldsRoundTrip() throws {
        let context = try makeContext()

        let lapId = UUID()
        let lap = LapData(
            lapNumber: 0,
            lapTime: 61.5,
            maxSpeed: 27.0,
            avgSpeed: 19.0,
            id: lapId,
            startT: 5.25,
            endT: 66.75,
            isComplete: false,
            isOutLap: true
        )
        context.insert(lap)
        try context.save()

        let rows = try context.fetch(FetchDescriptor<LapData>())
        let row = try #require(rows.first)
        #expect(row.id == lapId)
        #expect(row.startT == 5.25)
        #expect(row.endT == 66.75)
        #expect(row.isComplete == false)
        #expect(row.isOutLap == true)
    }

    @Test("LapData applies V2 defaults for legacy call sites")
    func lapDataDefaults() throws {
        let context = try makeContext()

        // The legacy 4-argument initializer must still compile and yield safe defaults.
        let lap = LapData(lapNumber: 1, lapTime: 45.0, maxSpeed: 30.0, avgSpeed: 25.0)
        context.insert(lap)
        try context.save()

        let rows = try context.fetch(FetchDescriptor<LapData>())
        let row = try #require(rows.first)
        #expect(row.isComplete == true)
        #expect(row.isOutLap == false)
        #expect(row.startT == nil)
        #expect(row.endT == nil)
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/LapDataSchemaTests`
Expected: FAIL — test target does not compile: `LapSession` has no `telemetryFileName`/`trackId`/`anchorWallEpoch`/`anchorUptime`/`state`/`schemaVersion`/`worstThermalState`, and `LapData` has no `id`/`startT`/`endT`/`isComplete`/`isOutLap` (nor the extended initializers).

- [ ] **Step 3: Add the V2 fields to `LapSession`**

Replace the entire contents of `lapCoachAi/Models/LapSession.swift` with:
```swift
// LapSession.swift
// LapCoachAI - SwiftData model for a complete lap session

import Foundation
import SwiftData

@Model
final class LapSession {
    var id: UUID
    var trackName: String
    var date: Date
    var totalLaps: Int
    var bestLapTime: Double // in seconds
    var userId: String?

    // MARK: - V2 recording-foundation fields
    // Additive; every one is optional or has a stored default so the V1->V2
    // change is an automatic SwiftData lightweight migration.
    var telemetryFileName: String?   // "<sessionUUID>.lct"; nil for legacy sessions
    var trackId: UUID?               // reference to a TrackModel row
    var anchorWallEpoch: Double?     // Date().timeIntervalSince1970 at session t=0 (video-sync anchor)
    var anchorUptime: Double?        // ProcessInfo.systemUptime at session t=0
    var state: String = "complete"   // "recording" | "complete" | "recovered"
    var schemaVersion: Int = 2
    var worstThermalState: Int?      // max ProcessInfo.ThermalState observed during the session

    // Cascade delete relationship to lap data
    @Relationship(deleteRule: .cascade, inverse: \LapData.session)
    var lapData: [LapData] = []

    init(
        id: UUID = UUID(),
        trackName: String,
        date: Date,
        totalLaps: Int,
        bestLapTime: Double,
        userId: String? = nil,
        telemetryFileName: String? = nil,
        trackId: UUID? = nil,
        anchorWallEpoch: Double? = nil,
        anchorUptime: Double? = nil,
        state: String = "complete",
        schemaVersion: Int = 2,
        worstThermalState: Int? = nil
    ) {
        self.id = id
        self.trackName = trackName
        self.date = date
        self.totalLaps = totalLaps
        self.bestLapTime = bestLapTime
        self.userId = userId
        self.telemetryFileName = telemetryFileName
        self.trackId = trackId
        self.anchorWallEpoch = anchorWallEpoch
        self.anchorUptime = anchorUptime
        self.state = state
        self.schemaVersion = schemaVersion
        self.worstThermalState = worstThermalState
    }

    // MARK: - Computed Properties

    /// Average speed across all laps in m/s
    var averageSpeed: Double {
        guard !lapData.isEmpty else { return 0 }
        let totalSpeed = lapData.reduce(0.0) { $0 + $1.avgSpeed }
        return totalSpeed / Double(lapData.count)
    }

    /// Average speed in km/h
    var averageSpeedKmh: Double {
        averageSpeed * 3.6
    }

    /// Total time of all laps combined
    var totalTime: Double {
        lapData.reduce(0.0) { $0 + $1.lapTime }
    }

    /// Formatted best lap time
    var formattedBestLapTime: String {
        bestLapTime > 0 ? bestLapTime.formattedTime() : "--:--"
    }

    /// Formatted total time
    var formattedTotalTime: String {
        totalTime.formattedTime()
    }

    // MARK: - Helper Methods

    /// Update best lap time from lap data
    func updateBestLapTime() {
        if let fastestLap = lapData.min(by: { $0.lapTime < $1.lapTime }) {
            bestLapTime = fastestLap.lapTime
        }
    }

    /// Update total laps count
    func updateTotalLaps() {
        totalLaps = lapData.count
    }
}
```

- [ ] **Step 4: Add the V2 fields to `LapData` (keeping the legacy `Track` struct intact)**

Replace the entire contents of `lapCoachAi/Models/LapData.swift` with:
```swift
// LapData.swift
// LapCoachAI - SwiftData model for individual lap data within a session

import Foundation
import SwiftData
import CoreLocation

@Model
final class LapData {
    var lapNumber: Int
    var lapTime: Double // in seconds
    var maxSpeed: Double // meters per second
    var avgSpeed: Double // meters per second

    // MARK: - V2 recording-foundation fields
    // Additive; defaulted so the V1->V2 change is an automatic lightweight migration.
    var id: UUID = UUID()            // stable key
    var startT: Double?              // session-relative seconds of the lap's start crossing
    var endT: Double?                // session-relative seconds of the lap's finish crossing
    var isComplete: Bool = true      // a stop-mid-lap partial is false
    var isOutLap: Bool = false       // the pit-out lap before the first crossing

    // Relationship back to session
    var session: LapSession?

    init(
        lapNumber: Int,
        lapTime: Double,
        maxSpeed: Double,
        avgSpeed: Double,
        id: UUID = UUID(),
        startT: Double? = nil,
        endT: Double? = nil,
        isComplete: Bool = true,
        isOutLap: Bool = false
    ) {
        self.lapNumber = lapNumber
        self.lapTime = lapTime
        self.maxSpeed = maxSpeed
        self.avgSpeed = avgSpeed
        self.id = id
        self.startT = startT
        self.endT = endT
        self.isComplete = isComplete
        self.isOutLap = isOutLap
    }

    // MARK: - Computed Properties

    /// Formatted lap time (mm:ss.SS)
    var formattedLapTime: String {
        lapTime.formattedTime()
    }

    /// Speed in km/h
    var maxSpeedKmh: Double {
        maxSpeed * 3.6
    }

    var avgSpeedKmh: Double {
        avgSpeed * 3.6
    }
}

// MARK: - Track Model for GPS Lap Timing (Phase 1B)
// Retained as-is: RecordSessionView still consumes Track.sampleTracks. Replacement
// by TrackModel in the view/view-model is a later task, not this schema change.

struct Track: Identifiable, Codable, Hashable {
    let id: UUID
    let name: String
    let startLatitude: Double
    let startLongitude: Double
    let finishLineRadius: Double

    init(id: UUID = UUID(), name: String, startLatitude: Double, startLongitude: Double, finishLineRadius: Double = 10.0) {
        self.id = id
        self.name = name
        self.startLatitude = startLatitude
        self.startLongitude = startLongitude
        self.finishLineRadius = finishLineRadius
    }

    var startCoordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: startLatitude, longitude: startLongitude)
    }

    var startLocation: CLLocation {
        CLLocation(latitude: startLatitude, longitude: startLongitude)
    }
}

extension Track {
    static let sampleTracks: [Track] = [
        Track(name: "ProKart Karachi", startLatitude: 24.926100, startLongitude: 67.092800, finishLineRadius: 15.0),
        Track(name: "Dubai Kartdrome", startLatitude: 25.050200, startLongitude: 55.241600, finishLineRadius: 12.0),
        Track(name: "Bahrain Karting Circuit", startLatitude: 26.032500, startLongitude: 50.510600, finishLineRadius: 15.0),
        Track(name: "Test Track (Current Location)", startLatitude: 37.3352, startLongitude: -122.0096, finishLineRadius: 10.0)
    ]
}
```

- [ ] **Step 5: Run test to verify it passes**

Run: `xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/LapDataSchemaTests`
Expected: PASS — all three tests green; the app target still compiles (existing `LapData(lapNumber:lapTime:maxSpeed:avgSpeed:)` and `LapSession(trackName:…)` call sites bind to the defaulted params).

- [ ] **Step 6: Commit**
```bash
git add lapCoachAi/Models/LapSession.swift lapCoachAi/Models/LapData.swift lapCoachAiTests/LapDataSchemaTests.swift && git commit -m "feat(recording): add V2 telemetry fields to LapSession and LapData"
```

- [ ] **Step 7: Write the failing test for `TrackModel`/`TrackGate`**

Create `lapCoachAiTests/TrackModelTests.swift`:
```swift
//
//  TrackModelTests.swift
//  lapCoachAiTests
//
//  TrackModel + TrackGate persist, relate, and cascade-delete through SwiftData.
//

import Testing
import Foundation
import SwiftData
@testable import lapCoachAi

@Suite("Track models")
struct TrackModelTests {

    /// Fresh in-memory context over the full V2 schema.
    private func makeContext() throws -> ModelContext {
        let schema = Schema([
            LapSession.self,
            LapData.self,
            TrackModel.self,
            TrackGate.self
        ])
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: schema, configurations: [config])
        return ModelContext(container)
    }

    @Test("TrackModel stores a gate and reloads the relationship")
    func trackGateRoundTrip() throws {
        let context = try makeContext()

        let track = TrackModel(
            name: "Cascade Circuit",
            legacyStartLat: 24.9261,
            legacyStartLon: 67.0928
        )
        let gate = TrackGate(
            kind: 0,
            orderIndex: 0,
            aLat: 24.9260,
            aLon: 67.0927,
            bLat: 24.9262,
            bLon: 67.0929,
            expectedBearing: 90.0,
            needsCalibration: false
        )
        gate.track = track
        track.gates = [gate]
        context.insert(track)
        context.insert(gate)
        try context.save()

        let tracks = try context.fetch(FetchDescriptor<TrackModel>())
        let savedTrack = try #require(tracks.first)
        #expect(savedTrack.name == "Cascade Circuit")
        #expect(savedTrack.legacyStartLat == 24.9261)
        #expect(savedTrack.legacyStartLon == 67.0928)
        #expect(savedTrack.gates.count == 1)

        let savedGate = try #require(savedTrack.gates.first)
        #expect(savedGate.kind == 0)
        #expect(savedGate.orderIndex == 0)
        #expect(savedGate.aLat == 24.9260)
        #expect(savedGate.bLon == 67.0929)
        #expect(savedGate.expectedBearing == 90.0)
        #expect(savedGate.needsCalibration == false)
        #expect(savedGate.track?.id == savedTrack.id)
    }

    @Test("Deleting a TrackModel cascade-deletes its gates")
    func trackCascadeDeletesGates() throws {
        let context = try makeContext()

        let track = TrackModel(name: "Cascade Circuit")
        let gateA = TrackGate(kind: 0, orderIndex: 0, expectedBearing: 90.0, needsCalibration: false)
        let gateB = TrackGate(kind: 1, orderIndex: 1, expectedBearing: 180.0, needsCalibration: true)
        gateA.track = track
        gateB.track = track
        track.gates = [gateA, gateB]
        context.insert(track)
        context.insert(gateA)
        context.insert(gateB)
        try context.save()

        #expect(try context.fetch(FetchDescriptor<TrackGate>()).count == 2)

        let savedTrack = try #require(try context.fetch(FetchDescriptor<TrackModel>()).first)
        context.delete(savedTrack)
        try context.save()

        let remainingGates = try context.fetch(FetchDescriptor<TrackGate>())
        #expect(remainingGates.isEmpty)
        #expect(try context.fetch(FetchDescriptor<TrackModel>()).isEmpty)
    }
}
```

- [ ] **Step 8: Run test to verify it fails**

Run: `xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/TrackModelTests`
Expected: FAIL — test target does not compile: `TrackModel` and `TrackGate` are undefined.

- [ ] **Step 9: Create the `TrackModel` and `TrackGate` models**

Create `lapCoachAi/Models/TrackModels.swift`:
```swift
// TrackModels.swift
// LapCoachAI - SwiftData models for tracks and their timing gates (recording foundation)

import Foundation
import SwiftData

/// A track a session can be recorded at. One entity per physical circuit.
@Model
final class TrackModel {
    var id: UUID
    var name: String
    var createdAt: Date
    var userId: String?

    // Seeded from the old hardcoded Track.sampleTracks so provisional gates can be derived.
    var legacyStartLat: Double?
    var legacyStartLon: Double?

    @Relationship(deleteRule: .cascade, inverse: \TrackGate.track)
    var gates: [TrackGate] = []

    init(
        id: UUID = UUID(),
        name: String,
        createdAt: Date = Date(),
        userId: String? = nil,
        legacyStartLat: Double? = nil,
        legacyStartLon: Double? = nil
    ) {
        self.id = id
        self.name = name
        self.createdAt = createdAt
        self.userId = userId
        self.legacyStartLat = legacyStartLat
        self.legacyStartLon = legacyStartLon
    }
}

/// A timing gate line on a track. One entity serves the start/finish line now and
/// sector splits later (`kind`). Only `startFinish` (kind 0) is used in this sub-project.
@Model
final class TrackGate {
    var id: UUID
    var track: TrackModel?
    var kind: Int              // 0 = startFinish, 1 = sector
    var orderIndex: Int        // sector ordering; 0 for start/finish
    var aLat: Double
    var aLon: Double
    var bLat: Double
    var bLon: Double
    var expectedBearing: Double // expected crossing course, degrees 0..<360
    var needsCalibration: Bool  // true until a clean drive-through captures the real line

    init(
        id: UUID = UUID(),
        track: TrackModel? = nil,
        kind: Int = 0,
        orderIndex: Int = 0,
        aLat: Double = 0,
        aLon: Double = 0,
        bLat: Double = 0,
        bLon: Double = 0,
        expectedBearing: Double = 0,
        needsCalibration: Bool = true
    ) {
        self.id = id
        self.track = track
        self.kind = kind
        self.orderIndex = orderIndex
        self.aLat = aLat
        self.aLon = aLon
        self.bLat = bLat
        self.bLon = bLon
        self.expectedBearing = expectedBearing
        self.needsCalibration = needsCalibration
    }
}
```

- [ ] **Step 10: Register the new models and harden `PersistenceController`**

Replace the entire contents of `lapCoachAi/Utilities/Persistence.swift` with:
```swift
// Persistence.swift
// LapCoachAI - SwiftData persistence configuration

import Foundation
import SwiftUI
import SwiftData

@MainActor
final class PersistenceController {
    static let shared = PersistenceController()

    let container: ModelContainer

    private init() {
        let schema = Schema([
            LapSession.self,
            LapData.self,
            TrackModel.self,
            TrackGate.self
        ])

        let modelConfiguration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: false)

        do {
            container = try ModelContainer(for: schema, configurations: [modelConfiguration])
        } catch {
            // A migration failure or on-disk corruption must never become a crash loop.
            // Back up the existing store to a *.corrupt-backup so the user keeps a
            // recoverable copy, then retry once with a fresh store.
            print("ModelContainer init failed: \(error). Backing up store and recreating.")
            PersistenceController.backupStoreFiles(for: modelConfiguration)
            do {
                container = try ModelContainer(for: schema, configurations: [modelConfiguration])
            } catch {
                fatalError("Could not initialize ModelContainer after backup-and-recreate: \(error)")
            }
        }
    }

    /// Renames the on-disk SQLite store (and its -shm/-wal sidecars) to timestamped
    /// `.corrupt-backup` files so a fresh store can be created in their place.
    private static func backupStoreFiles(for configuration: ModelConfiguration) {
        let fileManager = FileManager.default
        let storeURL = configuration.url
        let timestamp = Int(Date().timeIntervalSince1970)

        for suffix in ["", "-shm", "-wal"] {
            let source = URL(fileURLWithPath: storeURL.path + suffix)
            guard fileManager.fileExists(atPath: source.path) else { continue }
            let backup = URL(fileURLWithPath: storeURL.path + suffix + ".corrupt-backup-\(timestamp)")
            do {
                if fileManager.fileExists(atPath: backup.path) {
                    try fileManager.removeItem(at: backup)
                }
                try fileManager.moveItem(at: source, to: backup)
                print("Backed up \(source.lastPathComponent) -> \(backup.lastPathComponent)")
            } catch {
                print("Failed to back up \(source.lastPathComponent): \(error)")
            }
        }
    }

    // MARK: - Preview Container with Sample Data

    static var preview: ModelContainer = {
        let schema = Schema([
            LapSession.self,
            LapData.self,
            TrackModel.self,
            TrackGate.self
        ])

        let modelConfiguration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)

        do {
            let container = try ModelContainer(for: schema, configurations: [modelConfiguration])

            // Add sample data for previews
            let context = container.mainContext

            // Sample session 1
            let session1 = LapSession(
                trackName: "Speedway Circuit",
                date: Date().addingTimeInterval(-86400 * 2), // 2 days ago
                totalLaps: 3,
                bestLapTime: 45.32,
                userId: "preview_user"
            )

            let lap1 = LapData(lapNumber: 1, lapTime: 47.21, maxSpeed: 28.5, avgSpeed: 24.3)
            let lap2 = LapData(lapNumber: 2, lapTime: 45.32, maxSpeed: 30.2, avgSpeed: 25.8)
            let lap3 = LapData(lapNumber: 3, lapTime: 46.15, maxSpeed: 29.1, avgSpeed: 25.1)

            lap1.session = session1
            lap2.session = session1
            lap3.session = session1

            session1.lapData = [lap1, lap2, lap3]

            context.insert(session1)
            context.insert(lap1)
            context.insert(lap2)
            context.insert(lap3)

            // Sample session 2
            let session2 = LapSession(
                trackName: "Downtown Kart Track",
                date: Date().addingTimeInterval(-86400), // 1 day ago
                totalLaps: 5,
                bestLapTime: 52.18,
                userId: "preview_user"
            )

            let lap4 = LapData(lapNumber: 1, lapTime: 55.43, maxSpeed: 26.3, avgSpeed: 22.5)
            let lap5 = LapData(lapNumber: 2, lapTime: 53.21, maxSpeed: 27.8, avgSpeed: 23.2)
            let lap6 = LapData(lapNumber: 3, lapTime: 52.18, maxSpeed: 28.5, avgSpeed: 24.1)
            let lap7 = LapData(lapNumber: 4, lapTime: 53.87, maxSpeed: 27.2, avgSpeed: 23.5)
            let lap8 = LapData(lapNumber: 5, lapTime: 54.02, maxSpeed: 26.9, avgSpeed: 23.1)

            [lap4, lap5, lap6, lap7, lap8].forEach { $0.session = session2 }
            session2.lapData = [lap4, lap5, lap6, lap7, lap8]

            context.insert(session2)
            [lap4, lap5, lap6, lap7, lap8].forEach { context.insert($0) }

            return container
        } catch {
            fatalError("Could not create preview container: \(error)")
        }
    }()
}
```

- [ ] **Step 11: Run test to verify it passes**

Run: `xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/TrackModelTests`
Expected: PASS — both tests green; the app compiles with `TrackModel.self`/`TrackGate.self` registered in both `Schema` lists and the hardened container init.

- [ ] **Step 12: Commit**
```bash
git add lapCoachAi/Models/TrackModels.swift lapCoachAi/Utilities/Persistence.swift lapCoachAiTests/TrackModelTests.swift && git commit -m "feat(recording): add TrackModel/TrackGate and backup-and-recreate PersistenceController"
```


### Task 3: Telemetry value types + binary `.lct` codec

**Files:**
- Create: `lapCoachAi/Telemetry/TelemetryTypes.swift`
- Create: `lapCoachAi/Telemetry/TelemetryFormat.swift`
- Test: `lapCoachAiTests/TelemetryFormatTests.swift`

**Interfaces:**
- Consumes: `Foundation`, `Compression` only. No cross-task types.
- Produces (verbatim, consumed by Tasks 4/5/6/9/10/11/12): the value types `SessionTime`, `GPSSample`, `MotionSample`, `TelemetryEventKind`, `TelemetryEvent`, `ReanchorRecord`, `QualityRecord`, `TelemetryHeader`; and the codec:
```swift
enum ChunkKind: UInt8 { case gps = 1, motion = 2, event = 3, reanchor = 4, quality = 5 }
enum ChunkCodec: UInt8 { case raw = 0, lzfse = 1 }
enum TelemetryFormatError: Error, Equatable { case truncatedHeader, badMagic, unsupportedVersion(UInt16), compressionFailed }
enum TelemetryFormat {
    static let headerSize: Int; static let chunkHeaderSize: Int
    static let gpsRecordSize, motionRecordSize, eventRecordSize, reanchorRecordSize, qualityRecordSize: Int
    struct ChunkHeader: Equatable { var kind: UInt8; var codec: UInt8; var sampleCount: Int; var firstT: SessionTime; var byteLength: Int; var crc32: UInt32 }
    static func encodeHeader(_ h: TelemetryHeader) -> Data
    static func decodeHeader(_ data: Data) throws -> TelemetryHeader
    static func buildChunkBytes(kind: UInt8, codec: UInt8, sampleCount: Int, firstT: SessionTime, payload: Data) -> Data
    static func gpsChunk(_ samples: [GPSSample]) -> Data
    static func motionChunk(_ samples: [MotionSample]) -> Data
    static func eventChunk(_ events: [TelemetryEvent]) -> Data
    static func reanchorChunk(_ recs: [ReanchorRecord]) -> Data
    static func qualityChunk(_ recs: [QualityRecord]) -> Data
    static func scanChunk(_ data: Data, at offset: Int) -> (header: ChunkHeader, payload: Range<Int>, next: Int)?
    static func verifyCRC(_ data: Data, payload: Range<Int>, expected: UInt32) -> Bool
    static func logicalPayload(_ data: Data, header: ChunkHeader, payload: Range<Int>) -> Data?
    static func decodeGPSPayload(_ p: Data, count: Int) -> [GPSSample]
    static func decodeMotionPayload(_ p: Data, count: Int) -> [MotionSample]
    static func decodeEventPayload(_ p: Data, count: Int) -> [TelemetryEvent]
    static func decodeReanchorPayload(_ p: Data, count: Int) -> [ReanchorRecord]
    static func decodeQualityPayload(_ p: Data, count: Int) -> [QualityRecord]
}
```

- [ ] **Step 1: Write the failing test (types + header round-trip)**

Create `lapCoachAiTests/TelemetryFormatTests.swift`:
```swift
import Testing
import Foundation
@testable import lapCoachAi

struct TelemetryFormatTests {

    private func sampleHeader() -> TelemetryHeader {
        TelemetryHeader(formatVersion: 1,
                        sessionUUID: UUID(uuidString: "11111111-2222-3333-4444-555555555555")!,
                        anchorWallEpoch: 1_700_000_000.25,
                        anchorUptime: 12345.5)
    }

    @Test func headerRoundTrips() throws {
        let h = sampleHeader()
        let enc = TelemetryFormat.encodeHeader(h)
        #expect(enc.count == TelemetryFormat.headerSize)
        let dec = try TelemetryFormat.decodeHeader(enc)
        #expect(dec == h)
    }

    @Test func headerRejectsBadMagic() {
        var enc = TelemetryFormat.encodeHeader(sampleHeader())
        enc[enc.startIndex] = 0x00
        #expect(throws: TelemetryFormatError.badMagic) {
            _ = try TelemetryFormat.decodeHeader(enc)
        }
    }

    @Test func headerRejectsTruncated() {
        #expect(throws: TelemetryFormatError.truncatedHeader) {
            _ = try TelemetryFormat.decodeHeader(Data([0x4C, 0x43, 0x54, 0x31]))
        }
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/TelemetryFormatTests/headerRoundTrips`
Expected: FAIL — `TelemetryHeader` and `TelemetryFormat` are not defined (compile error).

- [ ] **Step 3: Write minimal implementation (types + header codec + primitives)**

Create `lapCoachAi/Telemetry/TelemetryTypes.swift`:
```swift
// TelemetryTypes.swift
// LapCoachAI — value types for the recording telemetry pipeline.
// These are the frozen cross-task contract; keep field names/order stable.

import Foundation
import simd

/// Seconds since the session anchor, monotonic (see ClockSync / spec §6.2).
typealias SessionTime = Double

struct GPSSample: Equatable {
    var t: SessionTime
    var latitude: Double
    var longitude: Double
    var altitude: Double
    var speed: Double            // m/s (<0 if invalid)
    var speedAccuracy: Double
    var course: Double           // degrees 0..<360 (<0 if invalid)
    var courseAccuracy: Double
    var horizontalAccuracy: Double
    var verticalAccuracy: Double
}

struct MotionSample: Equatable {
    var t: SessionTime
    var userAccel: SIMD3<Float>      // g, gravity removed
    var rotationRate: SIMD3<Float>   // rad/s
    var attitude: SIMD4<Float>       // quaternion, lane0 = w, lane1 = x, lane2 = y, lane3 = z
}

enum TelemetryEventKind: UInt8 { case lapCrossing = 1, background = 2, foreground = 3, gpsGap = 4, stationary = 5 }

struct TelemetryEvent: Equatable {
    var t: SessionTime
    var kind: TelemetryEventKind
    var lapNumber: UInt16
    var flags: UInt8             // bit0 = isOutLap, bit1 = isComplete
}

struct ReanchorRecord: Equatable { var wallEpoch: Double; var uptime: Double }

struct QualityRecord: Equatable {
    var t: SessionTime
    var vibrationRMS: Float
    var clipCount: UInt16
    var backgrounded: Bool
    var thermalState: UInt8
}

struct TelemetryHeader: Equatable {
    var formatVersion: UInt16    // = 1
    var sessionUUID: UUID
    var anchorWallEpoch: Double
    var anchorUptime: Double
}
```

Create `lapCoachAi/Telemetry/TelemetryFormat.swift`:
```swift
// TelemetryFormat.swift
// LapCoachAI — binary .lct codec (128-byte header + 20-byte chunk headers + records).
// Little-endian, append-only, per-chunk CRC32. Spec §5.2.

import Foundation
import Compression

// MARK: - Chunk taxonomy

enum ChunkKind: UInt8 { case gps = 1, motion = 2, event = 3, reanchor = 4, quality = 5 }
enum ChunkCodec: UInt8 { case raw = 0, lzfse = 1 }

enum TelemetryFormatError: Error, Equatable {
    case truncatedHeader
    case badMagic
    case unsupportedVersion(UInt16)
    case compressionFailed
}

// MARK: - Constants

enum TelemetryFormat {
    static let magic: [UInt8] = [0x4C, 0x43, 0x54, 0x31]   // "LCT1"
    static let version: UInt16 = 1
    static let headerSize = 128
    static let chunkHeaderSize = 20
    static let gpsRecordSize = 52
    static let motionRecordSize = 24
    static let eventRecordSize = 16
    static let reanchorRecordSize = 16
    static let qualityRecordSize = 16

    static func logicalRecordSize(kind: ChunkKind) -> Int {
        switch kind {
        case .gps: return gpsRecordSize
        case .motion: return motionRecordSize
        case .event: return eventRecordSize
        case .reanchor: return reanchorRecordSize
        case .quality: return qualityRecordSize
        }
    }
}

// MARK: - Little-endian append helpers

extension Data {
    mutating func putU8(_ v: UInt8)  { append(v) }
    mutating func putU16(_ v: UInt16) { var x = v.littleEndian; Swift.withUnsafeBytes(of: &x) { append(contentsOf: $0) } }
    mutating func putU32(_ v: UInt32) { var x = v.littleEndian; Swift.withUnsafeBytes(of: &x) { append(contentsOf: $0) } }
    mutating func putU64(_ v: UInt64) { var x = v.littleEndian; Swift.withUnsafeBytes(of: &x) { append(contentsOf: $0) } }
    mutating func putI16(_ v: Int16)  { putU16(UInt16(bitPattern: v)) }
    mutating func putF32(_ v: Float)  { putU32(v.bitPattern) }
    mutating func putF64(_ v: Double) { putU64(v.bitPattern) }
}

// MARK: - Little-endian reads at a logical (0-based) offset within a Data

enum LE {
    static func u8(_ d: Data, _ i: Int) -> UInt8 { d[d.startIndex + i] }
    static func u16(_ d: Data, _ i: Int) -> UInt16 {
        let b = d.startIndex + i
        return UInt16(d[b]) | (UInt16(d[b + 1]) << 8)
    }
    static func u32(_ d: Data, _ i: Int) -> UInt32 {
        let b = d.startIndex + i
        return UInt32(d[b]) | (UInt32(d[b + 1]) << 8) | (UInt32(d[b + 2]) << 16) | (UInt32(d[b + 3]) << 24)
    }
    static func u64(_ d: Data, _ i: Int) -> UInt64 {
        let b = d.startIndex + i
        var v: UInt64 = 0
        for k in 0..<8 { v |= UInt64(d[b + k]) << (8 * k) }
        return v
    }
    static func i16(_ d: Data, _ i: Int) -> Int16 { Int16(bitPattern: u16(d, i)) }
    static func f32(_ d: Data, _ i: Int) -> Float { Float(bitPattern: u32(d, i)) }
    static func f64(_ d: Data, _ i: Int) -> Double { Double(bitPattern: u64(d, i)) }
}

// MARK: - CRC32 (IEEE, poly 0xEDB88320)

enum CRC32 {
    private static let table: [UInt32] = (0..<256).map { i -> UInt32 in
        var c = UInt32(i)
        for _ in 0..<8 { c = (c & 1) != 0 ? (0xEDB88320 ^ (c >> 1)) : (c >> 1) }
        return c
    }
    static func checksum(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFFFFFF
        for b in data { crc = table[Int((crc ^ UInt32(b)) & 0xFF)] ^ (crc >> 8) }
        return crc ^ 0xFFFFFFFF
    }
}

// MARK: - lzfse

extension TelemetryFormat {
    static func lzfseCompress(_ src: Data) -> Data? {
        if src.isEmpty { return Data() }
        let cap = src.count + 1024
        var dst = Data(count: cap)
        let n = dst.withUnsafeMutableBytes { dp -> Int in
            src.withUnsafeBytes { sp -> Int in
                compression_encode_buffer(dp.bindMemory(to: UInt8.self).baseAddress!, cap,
                                          sp.bindMemory(to: UInt8.self).baseAddress!, src.count,
                                          nil, COMPRESSION_LZFSE)
            }
        }
        return n == 0 ? nil : Data(dst.prefix(n))
    }
    static func lzfseDecompress(_ src: Data, expectedSize: Int) -> Data? {
        if expectedSize == 0 { return Data() }
        var dst = Data(count: expectedSize)
        let n = dst.withUnsafeMutableBytes { dp -> Int in
            src.withUnsafeBytes { sp -> Int in
                compression_decode_buffer(dp.bindMemory(to: UInt8.self).baseAddress!, expectedSize,
                                          sp.bindMemory(to: UInt8.self).baseAddress!, src.count,
                                          nil, COMPRESSION_LZFSE)
            }
        }
        return n == expectedSize ? dst : nil
    }
}

// MARK: - Header codec

extension TelemetryFormat {
    static func encodeHeader(_ h: TelemetryHeader) -> Data {
        var d = Data(capacity: headerSize)
        d.append(contentsOf: magic)                                   // 4
        d.putU16(h.formatVersion)                                     // 2
        d.putU16(0)                                                   // 2 flags
        Swift.withUnsafeBytes(of: h.sessionUUID.uuid) { d.append(contentsOf: $0) } // 16
        d.putF64(h.anchorWallEpoch)                                   // 8
        d.putF64(h.anchorUptime)                                      // 8
        if d.count < headerSize { d.append(contentsOf: [UInt8](repeating: 0, count: headerSize - d.count)) }
        return d
    }

    static func decodeHeader(_ data: Data) throws -> TelemetryHeader {
        guard data.count >= headerSize else { throw TelemetryFormatError.truncatedHeader }
        let s = data.startIndex
        guard Array(data[s..<(s + 4)]) == magic else { throw TelemetryFormatError.badMagic }
        let version = LE.u16(data, 4)
        guard version == self.version else { throw TelemetryFormatError.unsupportedVersion(version) }
        let uuidBytes = [UInt8](data[(s + 8)..<(s + 24)])
        let uuid = uuidBytes.withUnsafeBytes { UUID(uuid: $0.load(as: uuid_t.self)) }
        return TelemetryHeader(formatVersion: version, sessionUUID: uuid,
                               anchorWallEpoch: LE.f64(data, 24), anchorUptime: LE.f64(data, 32))
    }
}
```

- [ ] **Step 4: Run test to verify it passes**

Run: `xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/TelemetryFormatTests/headerRoundTrips -only-testing:lapCoachAiTests/TelemetryFormatTests/headerRejectsBadMagic -only-testing:lapCoachAiTests/TelemetryFormatTests/headerRejectsTruncated`
Expected: PASS

- [ ] **Step 5: Write the failing test (chunk framework + GPS + robustness)**

Add these methods to `struct TelemetryFormatTests`:
```swift
    private func sampleGPS(t: Double = 12.5, lat: Double = 24.9261, lon: Double = 67.0928) -> GPSSample {
        GPSSample(t: t, latitude: lat, longitude: lon, altitude: 15.3, speed: 22.4,
                  speedAccuracy: 1.2, course: 91.5, courseAccuracy: 3.0,
                  horizontalAccuracy: 4.5, verticalAccuracy: 6.0)
    }

    @Test func gpsChunkRoundTrips() throws {
        let g = sampleGPS()
        let chunk = TelemetryFormat.gpsChunk([g])
        let scanned = try #require(TelemetryFormat.scanChunk(chunk, at: 0))
        #expect(scanned.header.kind == ChunkKind.gps.rawValue)
        #expect(scanned.header.codec == ChunkCodec.raw.rawValue)
        #expect(scanned.header.sampleCount == 1)
        #expect(scanned.next == chunk.count)
        #expect(TelemetryFormat.verifyCRC(chunk, payload: scanned.payload, expected: scanned.header.crc32))
        let payload = try #require(TelemetryFormat.logicalPayload(chunk, header: scanned.header, payload: scanned.payload))
        let out = TelemetryFormat.decodeGPSPayload(payload, count: scanned.header.sampleCount)
        #expect(out.count == 1)
        let r = out[0]
        #expect(r.t == 12.5)
        #expect(r.latitude == 24.9261)     // Float64 → exact
        #expect(r.longitude == 67.0928)
        #expect(abs(r.altitude - 15.3) < 0.001)          // Float32 fields → tolerance
        #expect(abs(r.speed - 22.4) < 0.001)
        #expect(abs(r.horizontalAccuracy - 4.5) < 0.0005)
    }

    @Test func crcMismatchDetected() throws {
        var chunk = TelemetryFormat.gpsChunk([sampleGPS()])
        chunk[chunk.startIndex + TelemetryFormat.chunkHeaderSize] ^= 0xFF   // corrupt first payload byte
        let scanned = try #require(TelemetryFormat.scanChunk(chunk, at: 0))
        #expect(!TelemetryFormat.verifyCRC(chunk, payload: scanned.payload, expected: scanned.header.crc32))
    }

    @Test func unknownChunkSkippedByLength() throws {
        var file = TelemetryFormat.encodeHeader(sampleHeader())
        file.append(TelemetryFormat.buildChunkBytes(kind: 99, codec: 0, sampleCount: 3,
                                                    firstT: 0, payload: Data(repeating: 0xAB, count: 10)))
        file.append(TelemetryFormat.gpsChunk([sampleGPS()]))

        let first = try #require(TelemetryFormat.scanChunk(file, at: TelemetryFormat.headerSize))
        #expect(first.header.kind == 99)
        #expect(ChunkKind(rawValue: first.header.kind) == nil)   // reader ignores decode, still advances
        let second = try #require(TelemetryFormat.scanChunk(file, at: first.next))
        #expect(second.header.kind == ChunkKind.gps.rawValue)
        #expect(second.next == file.count)
        let payload = try #require(TelemetryFormat.logicalPayload(file, header: second.header, payload: second.payload))
        #expect(TelemetryFormat.decodeGPSPayload(payload, count: second.header.sampleCount)[0].latitude == 24.9261)
    }

    @Test func truncatedTailReturnsNil() throws {
        var file = TelemetryFormat.encodeHeader(sampleHeader())
        file.append(TelemetryFormat.gpsChunk([sampleGPS()]))
        file.removeLast(10)     // tear the final payload
        #expect(TelemetryFormat.scanChunk(file, at: TelemetryFormat.headerSize) == nil)

        var stub = TelemetryFormat.encodeHeader(sampleHeader())
        stub.append(Data([1, 0, 1, 0, 5]))   // < 20-byte chunk header
        #expect(TelemetryFormat.scanChunk(stub, at: TelemetryFormat.headerSize) == nil)
    }
```

- [ ] **Step 6: Run test to verify it fails**

Run: `xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/TelemetryFormatTests/gpsChunkRoundTrips`
Expected: FAIL — `gpsChunk`, `buildChunkBytes`, `scanChunk`, `verifyCRC`, `logicalPayload`, `decodeGPSPayload` not defined (compile error).

- [ ] **Step 7: Write minimal implementation (chunk framework + GPS payload)**

Append to `lapCoachAi/Telemetry/TelemetryFormat.swift`:
```swift
// MARK: - Chunk assembly & scanning

extension TelemetryFormat {
    struct ChunkHeader: Equatable {
        var kind: UInt8
        var codec: UInt8
        var sampleCount: Int
        var firstT: SessionTime
        var byteLength: Int
        var crc32: UInt32
    }

    /// Builds a full chunk (20-byte header + on-disk payload). `payload` is the post-codec
    /// bytes; CRC32 is computed over exactly those bytes.
    static func buildChunkBytes(kind: UInt8, codec: UInt8, sampleCount: Int,
                                firstT: SessionTime, payload: Data) -> Data {
        var d = Data(capacity: chunkHeaderSize + payload.count)
        d.putU8(kind)
        d.putU8(codec)
        d.putU16(UInt16(sampleCount))
        d.putF64(firstT)
        d.putU32(UInt32(payload.count))
        d.putU32(CRC32.checksum(payload))
        d.append(payload)
        return d
    }

    static func buildChunk(kind: ChunkKind, codec: ChunkCodec, sampleCount: Int,
                           firstT: SessionTime, payload: Data) -> Data {
        buildChunkBytes(kind: kind.rawValue, codec: codec.rawValue,
                        sampleCount: sampleCount, firstT: firstT, payload: payload)
    }

    /// Reads the chunk header at logical `offset`. Returns the header, the payload byte range,
    /// and the offset of the next chunk — or nil when a full header+payload does not remain
    /// (a torn tail). CRC is NOT verified here.
    static func scanChunk(_ data: Data, at offset: Int) -> (header: ChunkHeader, payload: Range<Int>, next: Int)? {
        guard offset >= 0, data.count - offset >= chunkHeaderSize else { return nil }
        let byteLength = Int(LE.u32(data, offset + 12))
        let payloadStart = offset + chunkHeaderSize
        guard byteLength >= 0, data.count - payloadStart >= byteLength else { return nil }
        let header = ChunkHeader(kind: LE.u8(data, offset),
                                 codec: LE.u8(data, offset + 1),
                                 sampleCount: Int(LE.u16(data, offset + 2)),
                                 firstT: LE.f64(data, offset + 4),
                                 byteLength: byteLength,
                                 crc32: LE.u32(data, offset + 16))
        return (header, payloadStart..<(payloadStart + byteLength), payloadStart + byteLength)
    }

    static func verifyCRC(_ data: Data, payload: Range<Int>, expected: UInt32) -> Bool {
        let s = data.startIndex
        return CRC32.checksum(Data(data[(s + payload.lowerBound)..<(s + payload.upperBound)])) == expected
    }

    /// Returns the logical (decompressed) payload for a chunk, or nil on failure.
    static func logicalPayload(_ data: Data, header: ChunkHeader, payload: Range<Int>) -> Data? {
        let s = data.startIndex
        let slice = Data(data[(s + payload.lowerBound)..<(s + payload.upperBound)])
        guard let kind = ChunkKind(rawValue: header.kind) else { return slice }
        if header.codec == ChunkCodec.lzfse.rawValue {
            return lzfseDecompress(slice, expectedSize: header.sampleCount * logicalRecordSize(kind: kind))
        }
        return slice
    }
}

// MARK: - GPS records

extension TelemetryFormat {
    static func encodeGPSPayload(_ samples: [GPSSample]) -> Data {
        var d = Data(capacity: samples.count * gpsRecordSize)
        for s in samples {
            d.putF64(s.t)
            d.putF64(s.latitude)
            d.putF64(s.longitude)
            d.putF32(Float(s.altitude))
            d.putF32(Float(s.speed))
            d.putF32(Float(s.speedAccuracy))
            d.putF32(Float(s.course))
            d.putF32(Float(s.courseAccuracy))
            d.putF32(Float(s.horizontalAccuracy))
            d.putF32(Float(s.verticalAccuracy))
        }
        return d
    }

    static func decodeGPSPayload(_ p: Data, count: Int) -> [GPSSample] {
        var out: [GPSSample] = []; out.reserveCapacity(count)
        var o = 0
        for _ in 0..<count {
            out.append(GPSSample(t: LE.f64(p, o),
                                 latitude: LE.f64(p, o + 8),
                                 longitude: LE.f64(p, o + 16),
                                 altitude: Double(LE.f32(p, o + 24)),
                                 speed: Double(LE.f32(p, o + 28)),
                                 speedAccuracy: Double(LE.f32(p, o + 32)),
                                 course: Double(LE.f32(p, o + 36)),
                                 courseAccuracy: Double(LE.f32(p, o + 40)),
                                 horizontalAccuracy: Double(LE.f32(p, o + 44)),
                                 verticalAccuracy: Double(LE.f32(p, o + 48))))
            o += gpsRecordSize
        }
        return out
    }

    static func gpsChunk(_ samples: [GPSSample]) -> Data {
        buildChunk(kind: .gps, codec: .raw, sampleCount: samples.count,
                   firstT: samples.first?.t ?? 0, payload: encodeGPSPayload(samples))
    }
}
```

- [ ] **Step 8: Run test to verify it passes**

Run: `xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/TelemetryFormatTests/gpsChunkRoundTrips -only-testing:lapCoachAiTests/TelemetryFormatTests/crcMismatchDetected -only-testing:lapCoachAiTests/TelemetryFormatTests/unknownChunkSkippedByLength -only-testing:lapCoachAiTests/TelemetryFormatTests/truncatedTailReturnsNil`
Expected: PASS

- [ ] **Step 9: Write the failing test (motion quantization + lzfse, event/reanchor/quality)**

Add these methods to `struct TelemetryFormatTests`:
```swift
    @Test func motionQuantizationRoundTripsWithLZFSE() throws {
        var samples: [MotionSample] = []
        for i in 0..<300 {
            samples.append(MotionSample(
                t: Double(i) * 0.01,
                userAccel: SIMD3<Float>(0.123, -1.045, 0.500),
                rotationRate: SIMD3<Float>(0.010, -0.250, 1.333),
                attitude: SIMD4<Float>(0.7071, 0.0, 0.7071, 0.0)))
        }
        let chunk = TelemetryFormat.motionChunk(samples)
        let scanned = try #require(TelemetryFormat.scanChunk(chunk, at: 0))
        #expect(scanned.header.kind == ChunkKind.motion.rawValue)
        #expect(scanned.header.codec == ChunkCodec.lzfse.rawValue)   // near-constant stream compresses
        #expect(scanned.header.sampleCount == 300)
        let payload = try #require(TelemetryFormat.logicalPayload(chunk, header: scanned.header, payload: scanned.payload))
        #expect(payload.count == 300 * TelemetryFormat.motionRecordSize)
        let out = TelemetryFormat.decodeMotionPayload(payload, count: scanned.header.sampleCount)
        #expect(out.count == 300)
        let s0 = out[0]
        #expect(abs(s0.userAccel.x - 0.123) < 0.001)        // 1 mg scale
        #expect(abs(s0.userAccel.y - (-1.045)) < 0.001)
        #expect(abs(s0.userAccel.z - 0.500) < 0.001)
        #expect(abs(s0.rotationRate.y - (-0.250)) < 0.001)  // 0.001 rad/s scale
        #expect(abs(s0.rotationRate.z - 1.333) < 0.001)
        #expect(abs(s0.attitude[0] - 0.7071) < 0.0001)      // 1/32767 scale
        #expect(abs(s0.attitude[2] - 0.7071) < 0.0001)
        #expect(abs(s0.t) < 0.0005)                          // t stored as Float32
        #expect(abs(out[299].t - 2.99) < 0.005)
    }

    @Test func eventReanchorQualityRoundTrip() throws {
        let e = TelemetryEvent(t: 45.25, kind: .lapCrossing, lapNumber: 3, flags: 0b10)
        let ec = TelemetryFormat.eventChunk([e])
        let es = try #require(TelemetryFormat.scanChunk(ec, at: 0))
        let ep = try #require(TelemetryFormat.logicalPayload(ec, header: es.header, payload: es.payload))
        #expect(TelemetryFormat.decodeEventPayload(ep, count: 1)[0] == e)

        let r = ReanchorRecord(wallEpoch: 1_700_000_030.0, uptime: 12375.5)
        let rc = TelemetryFormat.reanchorChunk([r])
        let rs = try #require(TelemetryFormat.scanChunk(rc, at: 0))
        let rp = try #require(TelemetryFormat.logicalPayload(rc, header: rs.header, payload: rs.payload))
        #expect(TelemetryFormat.decodeReanchorPayload(rp, count: 1)[0] == r)

        let q = QualityRecord(t: 10.0, vibrationRMS: 0.42, clipCount: 5, backgrounded: true, thermalState: 2)
        let qc = TelemetryFormat.qualityChunk([q])
        let qs = try #require(TelemetryFormat.scanChunk(qc, at: 0))
        let qp = try #require(TelemetryFormat.logicalPayload(qc, header: qs.header, payload: qs.payload))
        let q2 = TelemetryFormat.decodeQualityPayload(qp, count: 1)[0]
        #expect(q2.clipCount == 5)
        #expect(q2.backgrounded)
        #expect(q2.thermalState == 2)
        #expect(abs(q2.vibrationRMS - 0.42) < 1e-6)
        #expect(abs(q2.t - 10.0) < 0.001)
    }
```

- [ ] **Step 10: Run test to verify it fails**

Run: `xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/TelemetryFormatTests/motionQuantizationRoundTripsWithLZFSE`
Expected: FAIL — `motionChunk`, `decodeMotionPayload`, `eventChunk`, `reanchorChunk`, `qualityChunk`, `decodeEventPayload`, `decodeReanchorPayload`, `decodeQualityPayload` not defined (compile error).

- [ ] **Step 11: Write minimal implementation (motion + event + reanchor + quality)**

Append to `lapCoachAi/Telemetry/TelemetryFormat.swift`:
```swift
// MARK: - Motion records (int16-quantized, lzfse per chunk)

extension TelemetryFormat {
    static let motionAccelScale: Float = 0.001      // g per count (1 mg)
    static let motionRateScale: Float = 0.001       // rad/s per count
    static let motionQuatScale: Float = 1.0 / 32767.0

    private static func quantize(_ v: Float, _ scale: Float) -> Int16 {
        let r = (v / scale).rounded()
        if r >= 32767 { return 32767 }
        if r <= -32768 { return -32768 }
        return Int16(r)
    }

    static func encodeMotionPayload(_ samples: [MotionSample]) -> Data {
        var d = Data(capacity: samples.count * motionRecordSize)
        for s in samples {
            d.putF32(Float(s.t))
            d.putI16(quantize(s.userAccel[0], motionAccelScale))
            d.putI16(quantize(s.userAccel[1], motionAccelScale))
            d.putI16(quantize(s.userAccel[2], motionAccelScale))
            d.putI16(quantize(s.rotationRate[0], motionRateScale))
            d.putI16(quantize(s.rotationRate[1], motionRateScale))
            d.putI16(quantize(s.rotationRate[2], motionRateScale))
            d.putI16(quantize(s.attitude[0], motionQuatScale))
            d.putI16(quantize(s.attitude[1], motionQuatScale))
            d.putI16(quantize(s.attitude[2], motionQuatScale))
            d.putI16(quantize(s.attitude[3], motionQuatScale))
        }
        return d
    }

    static func decodeMotionPayload(_ p: Data, count: Int) -> [MotionSample] {
        var out: [MotionSample] = []; out.reserveCapacity(count)
        var o = 0
        for _ in 0..<count {
            let t = Double(LE.f32(p, o))
            let acc = SIMD3<Float>(Float(LE.i16(p, o + 4)) * motionAccelScale,
                                   Float(LE.i16(p, o + 6)) * motionAccelScale,
                                   Float(LE.i16(p, o + 8)) * motionAccelScale)
            let rot = SIMD3<Float>(Float(LE.i16(p, o + 10)) * motionRateScale,
                                   Float(LE.i16(p, o + 12)) * motionRateScale,
                                   Float(LE.i16(p, o + 14)) * motionRateScale)
            let att = SIMD4<Float>(Float(LE.i16(p, o + 16)) * motionQuatScale,
                                   Float(LE.i16(p, o + 18)) * motionQuatScale,
                                   Float(LE.i16(p, o + 20)) * motionQuatScale,
                                   Float(LE.i16(p, o + 22)) * motionQuatScale)
            out.append(MotionSample(t: t, userAccel: acc, rotationRate: rot, attitude: att))
            o += motionRecordSize
        }
        return out
    }

    static func motionChunk(_ samples: [MotionSample]) -> Data {
        let raw = encodeMotionPayload(samples)
        let first = SessionTime(samples.first?.t ?? 0)
        if let comp = lzfseCompress(raw), comp.count < raw.count {
            return buildChunk(kind: .motion, codec: .lzfse, sampleCount: samples.count, firstT: first, payload: comp)
        }
        return buildChunk(kind: .motion, codec: .raw, sampleCount: samples.count, firstT: first, payload: raw)
    }
}

// MARK: - Event records

extension TelemetryFormat {
    static func encodeEventPayload(_ events: [TelemetryEvent]) -> Data {
        var d = Data(capacity: events.count * eventRecordSize)
        for e in events {
            d.putF64(e.t)               // 8
            d.putU8(e.kind.rawValue)    // 1
            d.putU8(e.flags)            // 1
            d.putU16(e.lapNumber)       // 2
            d.putU32(0)                 // 4 pad → 16
        }
        return d
    }

    static func decodeEventPayload(_ p: Data, count: Int) -> [TelemetryEvent] {
        var out: [TelemetryEvent] = []; out.reserveCapacity(count)
        var o = 0
        for _ in 0..<count {
            let t = LE.f64(p, o)
            let kind = TelemetryEventKind(rawValue: LE.u8(p, o + 8)) ?? .lapCrossing
            let flags = LE.u8(p, o + 9)
            let lap = LE.u16(p, o + 10)
            out.append(TelemetryEvent(t: t, kind: kind, lapNumber: lap, flags: flags))
            o += eventRecordSize
        }
        return out
    }

    static func eventChunk(_ events: [TelemetryEvent]) -> Data {
        buildChunk(kind: .event, codec: .raw, sampleCount: events.count,
                   firstT: events.first?.t ?? 0, payload: encodeEventPayload(events))
    }
}

// MARK: - Reanchor records

extension TelemetryFormat {
    static func encodeReanchorPayload(_ recs: [ReanchorRecord]) -> Data {
        var d = Data(capacity: recs.count * reanchorRecordSize)
        for r in recs { d.putF64(r.wallEpoch); d.putF64(r.uptime) }   // 16
        return d
    }

    static func decodeReanchorPayload(_ p: Data, count: Int) -> [ReanchorRecord] {
        var out: [ReanchorRecord] = []; out.reserveCapacity(count)
        var o = 0
        for _ in 0..<count {
            out.append(ReanchorRecord(wallEpoch: LE.f64(p, o), uptime: LE.f64(p, o + 8)))
            o += reanchorRecordSize
        }
        return out
    }

    static func reanchorChunk(_ recs: [ReanchorRecord]) -> Data {
        // Reanchor is wall/uptime, not session-time indexed; firstT is unused (0).
        buildChunk(kind: .reanchor, codec: .raw, sampleCount: recs.count,
                   firstT: 0, payload: encodeReanchorPayload(recs))
    }
}

// MARK: - Quality records

extension TelemetryFormat {
    static func encodeQualityPayload(_ recs: [QualityRecord]) -> Data {
        var d = Data(capacity: recs.count * qualityRecordSize)
        for r in recs {
            d.putF32(Float(r.t))                // 4 firstT
            d.putF32(r.vibrationRMS)            // 4
            d.putU16(r.clipCount)              // 2
            d.putU8(r.backgrounded ? 1 : 0)    // 1
            d.putU8(r.thermalState)            // 1
            d.putU32(0)                         // 4 pad → 16
        }
        return d
    }

    static func decodeQualityPayload(_ p: Data, count: Int) -> [QualityRecord] {
        var out: [QualityRecord] = []; out.reserveCapacity(count)
        var o = 0
        for _ in 0..<count {
            out.append(QualityRecord(t: Double(LE.f32(p, o)),
                                     vibrationRMS: LE.f32(p, o + 4),
                                     clipCount: LE.u16(p, o + 8),
                                     backgrounded: LE.u8(p, o + 10) != 0,
                                     thermalState: LE.u8(p, o + 11)))
            o += qualityRecordSize
        }
        return out
    }

    static func qualityChunk(_ recs: [QualityRecord]) -> Data {
        buildChunk(kind: .quality, codec: .raw, sampleCount: recs.count,
                   firstT: recs.first?.t ?? 0, payload: encodeQualityPayload(recs))
    }
}
```

- [ ] **Step 12: Run test to verify it passes**

Run: `xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/TelemetryFormatTests`
Expected: PASS (all 9 tests)

- [ ] **Step 13: Commit**
```bash
git add lapCoachAi/Telemetry/TelemetryTypes.swift lapCoachAi/Telemetry/TelemetryFormat.swift lapCoachAiTests/TelemetryFormatTests.swift && git commit -m "feat(recording): telemetry value types + .lct binary codec"
```

---



### Task 4: TelemetryWriter actor

**Files:**
- Create: `lapCoachAi/Telemetry/TelemetryWriter.swift`
- Test: `lapCoachAiTests/TelemetryWriterTests.swift`

**Interfaces:**
- Consumes (from Task 3): `TelemetryHeader`, `GPSSample`, `MotionSample`, `TelemetryEvent`, `ReanchorRecord`, `QualityRecord`; `TelemetryFormat.encodeHeader(_:)`, `TelemetryFormat.gpsChunk(_:)`, `TelemetryFormat.motionChunk(_:)`, `TelemetryFormat.eventChunk(_:)`, `TelemetryFormat.reanchorChunk(_:)`, `TelemetryFormat.qualityChunk(_:)`.
- Produces (verbatim, consumed by Task 12 RecordingCoordinator):
```swift
actor TelemetryWriter {
    init(fileURL: URL, header: TelemetryHeader) throws
    func appendGPS(_ s: GPSSample)
    func appendMotionBatch(_ samples: [MotionSample], quality: QualityRecord)
    func appendEvent(_ e: TelemetryEvent)
    func appendReanchor(_ r: ReanchorRecord)
    func flush() throws
    func finalize() throws -> (gpsCount: Int, motionCount: Int)
    func abort()
}
```

- [ ] **Step 1: Write the failing test**

Create `lapCoachAiTests/TelemetryWriterTests.swift`:
```swift
import Testing
import Foundation
@testable import lapCoachAi

struct TelemetryWriterTests {

    private func tempURL() -> (dir: URL, file: URL) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("lct-writer-\(UUID().uuidString)", isDirectory: true)
        return (dir, dir.appendingPathComponent("session.lct"))
    }

    @Test func writesDecodableSessionThenFinalize() async throws {
        let (dir, url) = tempURL()
        defer { try? FileManager.default.removeItem(at: dir) }
        let header = TelemetryHeader(formatVersion: 1, sessionUUID: UUID(),
                                     anchorWallEpoch: 1_700_000_000, anchorUptime: 1000)
        let writer = try TelemetryWriter(fileURL: url, header: header)

        for i in 0..<5 {
            await writer.appendGPS(GPSSample(t: Double(i), latitude: 24.9 + Double(i) * 1e-4, longitude: 67.0,
                                             altitude: 10, speed: 20, speedAccuracy: 1, course: 90,
                                             courseAccuracy: 2, horizontalAccuracy: 5, verticalAccuracy: 6))
        }
        let motion = (0..<100).map {
            MotionSample(t: Double($0) * 0.01, userAccel: SIMD3<Float>(0.1, 0.2, 0.3),
                         rotationRate: SIMD3<Float>(0, 0, 0), attitude: SIMD4<Float>(1, 0, 0, 0))
        }
        await writer.appendMotionBatch(motion, quality: QualityRecord(t: 0, vibrationRMS: 0.1, clipCount: 0,
                                                                       backgrounded: false, thermalState: 0))
        await writer.appendEvent(TelemetryEvent(t: 2.5, kind: .lapCrossing, lapNumber: 0, flags: 0b01))
        let counts = try await writer.finalize()
        #expect(counts.gpsCount == 5)
        #expect(counts.motionCount == 100)

        let raw = try Data(contentsOf: url)
        #expect(raw.count > TelemetryFormat.headerSize)
        let decHeader = try TelemetryFormat.decodeHeader(raw)
        #expect(decHeader.sessionUUID == header.sessionUUID)

        var off = TelemetryFormat.headerSize
        var gps = 0, mot = 0, ev = 0
        while let scanned = TelemetryFormat.scanChunk(raw, at: off) {
            #expect(TelemetryFormat.verifyCRC(raw, payload: scanned.payload, expected: scanned.header.crc32))
            switch ChunkKind(rawValue: scanned.header.kind) {
            case .gps: gps += scanned.header.sampleCount
            case .motion: mot += scanned.header.sampleCount
            case .event: ev += scanned.header.sampleCount
            default: break
            }
            off = scanned.next
        }
        #expect(gps == 5)
        #expect(mot == 100)
        #expect(ev == 1)
    }

    @Test func abortDeletesFile() async throws {
        let (dir, url) = tempURL()
        defer { try? FileManager.default.removeItem(at: dir) }
        let writer = try TelemetryWriter(fileURL: url,
                                         header: TelemetryHeader(formatVersion: 1, sessionUUID: UUID(),
                                                                 anchorWallEpoch: 0, anchorUptime: 0))
        await writer.appendGPS(GPSSample(t: 0, latitude: 1, longitude: 2, altitude: 0, speed: 0,
                                         speedAccuracy: 0, course: 0, courseAccuracy: 0,
                                         horizontalAccuracy: 5, verticalAccuracy: 5))
        #expect(FileManager.default.fileExists(atPath: url.path))
        await writer.abort()
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/TelemetryWriterTests/abortDeletesFile`
Expected: FAIL — `TelemetryWriter` not defined (compile error).

- [ ] **Step 3: Write minimal implementation**

Create `lapCoachAi/Telemetry/TelemetryWriter.swift`:
```swift
// TelemetryWriter.swift
// LapCoachAI — append-only .lct writer. Sole owner of the session's telemetry FileHandle.
// Buffers GPS between writes; motion/event/reanchor/quality are written per call. Spec §5.2.

import Foundation

actor TelemetryWriter {
    private let fileURL: URL
    private let handle: FileHandle
    private var gpsBuffer: [GPSSample] = []
    private var gpsCount = 0
    private var motionCount = 0
    private var closed = false

    /// GPS is ~1 Hz; flush the buffer once it holds this many so a crash loses ≤ a few seconds.
    private let gpsFlushThreshold = 4

    init(fileURL: URL, header: TelemetryHeader) throws {
        self.fileURL = fileURL
        let dir = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        // Keep the whole Telemetry directory out of iCloud/iTunes backup (spec §5.2).
        var mutableDir = dir
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? mutableDir.setResourceValues(values)

        FileManager.default.createFile(atPath: fileURL.path, contents: nil)
        self.handle = try FileHandle(forWritingTo: fileURL)
        try handle.write(contentsOf: TelemetryFormat.encodeHeader(header))
    }

    func appendGPS(_ s: GPSSample) {
        gpsBuffer.append(s)
        if gpsBuffer.count >= gpsFlushThreshold { writeGPSChunk() }
    }

    func appendMotionBatch(_ samples: [MotionSample], quality: QualityRecord) {
        writeGPSChunk()   // tie GPS flush cadence to motion batch arrival (~1-2 Hz)
        if !samples.isEmpty {
            write(TelemetryFormat.motionChunk(samples))
            motionCount += samples.count
        }
        write(TelemetryFormat.qualityChunk([quality]))
    }

    func appendEvent(_ e: TelemetryEvent) {
        writeGPSChunk()   // keep events ordered after the GPS that preceded them
        write(TelemetryFormat.eventChunk([e]))
    }

    func appendReanchor(_ r: ReanchorRecord) {
        write(TelemetryFormat.reanchorChunk([r]))
    }

    func flush() throws {
        writeGPSChunk()
        try handle.synchronize()
    }

    func finalize() throws -> (gpsCount: Int, motionCount: Int) {
        writeGPSChunk()
        try handle.synchronize()
        try? handle.close()
        closed = true
        return (gpsCount, motionCount)
    }

    func abort() {
        try? handle.close()
        closed = true
        try? FileManager.default.removeItem(at: fileURL)
    }

    // MARK: - Private

    private func writeGPSChunk() {
        guard !gpsBuffer.isEmpty else { return }
        write(TelemetryFormat.gpsChunk(gpsBuffer))
        gpsCount += gpsBuffer.count
        gpsBuffer.removeAll(keepingCapacity: true)
    }

    private func write(_ data: Data) {
        guard !closed else { return }
        do { try handle.write(contentsOf: data) }
        catch { print("TelemetryWriter: write failed — \(error)") }
    }
}
```

- [ ] **Step 4: Run test to verify it passes**

Run: `xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/TelemetryWriterTests`
Expected: PASS (both tests)

- [ ] **Step 5: Commit**
```bash
git add lapCoachAi/Telemetry/TelemetryWriter.swift lapCoachAiTests/TelemetryWriterTests.swift && git commit -m "feat(recording): TelemetryWriter actor for append-only .lct capture"
```

---

### Task 5: TelemetryReader

**Files:**
- Create: `lapCoachAi/Telemetry/TelemetryReader.swift`
- Test: `lapCoachAiTests/TelemetryReaderTests.swift`

**Interfaces:**
- Consumes (from Task 3): `TelemetryFormat.decodeHeader(_:)`, `TelemetryFormat.scanChunk(_:at:)`, `TelemetryFormat.verifyCRC(_:payload:expected:)`, `TelemetryFormat.logicalPayload(_:header:payload:)`, `TelemetryFormat.decodeGPSPayload(_:count:)`, `TelemetryFormat.decodeMotionPayload(_:count:)`, `TelemetryFormat.decodeEventPayload(_:count:)`, `TelemetryFormat.ChunkHeader`, `ChunkKind`; value types `GPSSample`/`MotionSample`/`TelemetryEvent`/`TelemetryHeader`; `SessionTime`. Consumes `TelemetryWriter` (Task 4) in tests to produce fixtures.
- Produces (verbatim, consumed by Task 12 / SessionRecoveryService / sub-project 2):
```swift
final class TelemetryReader {
    init(fileURL: URL) throws
    var header: TelemetryHeader { get }
    func gpsSamples(in range: ClosedRange<SessionTime>) -> [GPSSample]
    func motionSamples(in range: ClosedRange<SessionTime>) -> [MotionSample]
    func events() -> [TelemetryEvent]
    func allGPS() -> [GPSSample]
}
```

- [ ] **Step 1: Write the failing test**

Create `lapCoachAiTests/TelemetryReaderTests.swift`:
```swift
import Testing
import Foundation
@testable import lapCoachAi

struct TelemetryReaderTests {

    private func tempDir() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("lct-reader-\(UUID().uuidString)", isDirectory: true)
    }
    private func makeHeader() -> TelemetryHeader {
        TelemetryHeader(formatVersion: 1, sessionUUID: UUID(), anchorWallEpoch: 1_700_000_000, anchorUptime: 500)
    }
    private func gps(_ t: Double) -> GPSSample {
        GPSSample(t: t, latitude: 24.9 + t * 1e-5, longitude: 67.0, altitude: 10, speed: 20,
                  speedAccuracy: 1, course: 90, courseAccuracy: 2, horizontalAccuracy: 5, verticalAccuracy: 6)
    }
    private func motionBatch(base: Double) -> [MotionSample] {
        (0..<100).map { MotionSample(t: base + Double($0) * 0.01, userAccel: SIMD3<Float>(0.1, 0, 0),
                                     rotationRate: SIMD3<Float>(0, 0, 0), attitude: SIMD4<Float>(1, 0, 0, 0)) }
    }
    private func quality(_ t: Double) -> QualityRecord {
        QualityRecord(t: t, vibrationRMS: 0.1, clipCount: 0, backgrounded: false, thermalState: 0)
    }

    @Test func readsBackCountsAndEvents() async throws {
        let dir = tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("s.lct")
        let header = makeHeader()
        let writer = try TelemetryWriter(fileURL: url, header: header)
        for i in 0..<5 { await writer.appendGPS(gps(Double(i))) }
        await writer.appendMotionBatch(motionBatch(base: 0), quality: quality(0))
        await writer.appendEvent(TelemetryEvent(t: 2.5, kind: .lapCrossing, lapNumber: 1, flags: 0))
        _ = try await writer.finalize()

        let reader = try TelemetryReader(fileURL: url)
        #expect(reader.header.sessionUUID == header.sessionUUID)
        #expect(reader.allGPS().count == 5)
        #expect(reader.motionSamples(in: 0...10).count == 100)
        let events = reader.events()
        #expect(events.count == 1)
        #expect(events[0].kind == .lapCrossing)
        #expect(events[0].lapNumber == 1)
    }

    @Test func gpsTimeRangeSlicing() async throws {
        let dir = tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("s.lct")
        let writer = try TelemetryWriter(fileURL: url, header: makeHeader())
        for i in 0..<10 { await writer.appendGPS(gps(Double(i))) }   // chunks of 4,4,2 by threshold
        _ = try await writer.finalize()

        let reader = try TelemetryReader(fileURL: url)
        #expect(reader.allGPS().count == 10)
        let slice = reader.gpsSamples(in: 2.5...6.5)
        #expect(slice.map { Int($0.t.rounded()) } == [3, 4, 5, 6])
    }

    @Test func motionTimeRangeSlicing() async throws {
        let dir = tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("s.lct")
        let writer = try TelemetryWriter(fileURL: url, header: makeHeader())
        await writer.appendMotionBatch(motionBatch(base: 0), quality: quality(0))
        await writer.appendMotionBatch(motionBatch(base: 10), quality: quality(10))
        await writer.appendMotionBatch(motionBatch(base: 20), quality: quality(20))
        _ = try await writer.finalize()

        let reader = try TelemetryReader(fileURL: url)
        #expect(reader.motionSamples(in: 0...100).count == 300)
        let mid = reader.motionSamples(in: 9.0...11.0)
        #expect(mid.count == 100)                                   // only the base-10 batch
        #expect(mid.allSatisfy { $0.t >= 9.0 && $0.t <= 11.0 })
    }

    @Test func truncatedFinalChunkSkipped() async throws {
        let dir = tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("s.lct")
        let writer = try TelemetryWriter(fileURL: url, header: makeHeader())
        for i in 0..<10 { await writer.appendGPS(gps(Double(i))) }   // chunks of 4,4,2
        _ = try await writer.finalize()

        var raw = try Data(contentsOf: url)
        raw.removeLast(10)     // tear the final 2-sample chunk
        let tornURL = dir.appendingPathComponent("torn.lct")
        try raw.write(to: tornURL)

        let reader = try TelemetryReader(fileURL: tornURL)
        #expect(reader.allGPS().count == 8)   // last chunk dropped, first two survive
    }

    @Test func crcCorruptChunkExcluded() async throws {
        let dir = tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("s.lct")
        let writer = try TelemetryWriter(fileURL: url, header: makeHeader())
        for i in 0..<10 { await writer.appendGPS(gps(Double(i))) }   // chunks of 4,4,2
        _ = try await writer.finalize()

        var raw = try Data(contentsOf: url)
        raw[TelemetryFormat.headerSize + TelemetryFormat.chunkHeaderSize + 2] ^= 0xFF   // corrupt first chunk payload
        let corruptURL = dir.appendingPathComponent("corrupt.lct")
        try raw.write(to: corruptURL)

        let reader = try TelemetryReader(fileURL: corruptURL)
        #expect(reader.allGPS().count == 6)   // first 4-sample chunk fails CRC; other two survive
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/TelemetryReaderTests/readsBackCountsAndEvents`
Expected: FAIL — `TelemetryReader` not defined (compile error).

- [ ] **Step 3: Write minimal implementation**

Create `lapCoachAi/Telemetry/TelemetryReader.swift`:
```swift
// TelemetryReader.swift
// LapCoachAI — reads a finalized (or torn) .lct file. Builds a chunk index once, then
// answers time-ranged queries. CRC-failed and torn-tail chunks are excluded, never fatal.
// Spec §5.2 / §15.

import Foundation

final class TelemetryReader {

    let header: TelemetryHeader

    private let data: Data
    private let index: [IndexedChunk]

    private struct IndexedChunk {
        let header: TelemetryFormat.ChunkHeader
        let payload: Range<Int>
        let crcOK: Bool
    }

    init(fileURL: URL) throws {
        let data = try Data(contentsOf: fileURL, options: .mappedIfSafe)
        self.data = data
        self.header = try TelemetryFormat.decodeHeader(data)

        var idx: [IndexedChunk] = []
        var off = TelemetryFormat.headerSize
        while let scanned = TelemetryFormat.scanChunk(data, at: off) {
            let ok = TelemetryFormat.verifyCRC(data, payload: scanned.payload, expected: scanned.header.crc32)
            idx.append(IndexedChunk(header: scanned.header, payload: scanned.payload, crcOK: ok))
            off = scanned.next
        }
        self.index = idx
    }

    // MARK: - Whole-stream reads

    func allGPS() -> [GPSSample] {
        var out: [GPSSample] = []
        for c in index where c.crcOK && c.header.kind == ChunkKind.gps.rawValue {
            guard let p = TelemetryFormat.logicalPayload(data, header: c.header, payload: c.payload) else { continue }
            out.append(contentsOf: TelemetryFormat.decodeGPSPayload(p, count: c.header.sampleCount))
        }
        return out
    }

    func events() -> [TelemetryEvent] {
        var out: [TelemetryEvent] = []
        for c in index where c.crcOK && c.header.kind == ChunkKind.event.rawValue {
            guard let p = TelemetryFormat.logicalPayload(data, header: c.header, payload: c.payload) else { continue }
            out.append(contentsOf: TelemetryFormat.decodeEventPayload(p, count: c.header.sampleCount))
        }
        return out
    }

    // MARK: - Time-ranged reads

    func gpsSamples(in range: ClosedRange<SessionTime>) -> [GPSSample] {
        sliced(kind: .gps, range: range, decode: TelemetryFormat.decodeGPSPayload) { $0.t }
    }

    func motionSamples(in range: ClosedRange<SessionTime>) -> [MotionSample] {
        sliced(kind: .motion, range: range, decode: TelemetryFormat.decodeMotionPayload) { $0.t }
    }

    // MARK: - Private

    /// Chunks are appended in time order, so `firstT` is ascending. A chunk covers
    /// [firstT, nextChunkFirstT); decode only those whose span intersects `range`.
    private func sliced<T>(kind: ChunkKind,
                           range: ClosedRange<SessionTime>,
                           decode: (Data, Int) -> [T],
                           time: (T) -> SessionTime) -> [T] {
        let refs = index.filter { $0.crcOK && $0.header.kind == kind.rawValue }
        var out: [T] = []
        for i in refs.indices {
            let ref = refs[i]
            let nextFirst = (i + 1 < refs.count) ? refs[i + 1].header.firstT : SessionTime.greatestFiniteMagnitude
            if ref.header.firstT > range.upperBound { break }
            if nextFirst < range.lowerBound { continue }
            guard let p = TelemetryFormat.logicalPayload(data, header: ref.header, payload: ref.payload) else { continue }
            for rec in decode(p, ref.header.sampleCount) where range.contains(time(rec)) { out.append(rec) }
        }
        return out
    }
}
```

- [ ] **Step 4: Run test to verify it passes**

Run: `xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/TelemetryReaderTests`
Expected: PASS (all 5 tests)

- [ ] **Step 5: Commit**
```bash
git add lapCoachAi/Telemetry/TelemetryReader.swift lapCoachAiTests/TelemetryReaderTests.swift && git commit -m "feat(recording): TelemetryReader with chunk index + time-range slicing"
```


### Task 6: ClockSync

**Files:**
- Create: `lapCoachAi/Telemetry/ClockSync.swift` (core value type in Step 3; offline classifier extension added in Step 7)
- Test: `lapCoachAiTests/ClockSyncTests.swift` (core suite in Step 1; reanchor-classification suite appended in Step 5)

**Interfaces:**
- Consumes (from `lapCoachAi/Telemetry/TelemetryTypes.swift`, Task 3):
  - `typealias SessionTime = Double`
  - `struct ReanchorRecord: Equatable { var wallEpoch: Double; var uptime: Double }`
- Produces (relied on by LocationService Task 9 → `sessionTimeForGPS`, MotionService Task 10 → `sessionTimeForMotion`, RecordingCoordinator Task 12 → `start`/`reanchor`, and offline tooling / SessionRecoveryService → `classifyReanchorInterval`):
  - `static func start(now: () -> (wall: Double, uptime: Double)) -> ClockSync`
  - `func sessionTimeForMotion(motionTimestamp: Double) -> SessionTime`
  - `func sessionTimeForGPS(arrivalUptime: Double, fixAge: Double) -> SessionTime`
  - `func reanchor(now: () -> (wall: Double, uptime: Double)) -> ReanchorRecord`
  - `static func classifyReanchorInterval(from: ReanchorRecord, to: ReanchorRecord, nominalInterval: Double = 30, tolerance: Double = 0.5) -> ClockSync.ReanchorInterval`

- [ ] **Step 1: Write the failing test**

Create `lapCoachAiTests/ClockSyncTests.swift`:
```swift
//
//  ClockSyncTests.swift
//  lapCoachAiTests
//
//  Pure-logic tests for the monotonic session clock (design spec §6.2).
//  Deterministic `now` closures are injected so no wall/uptime read is real.
//

import Testing
@testable import lapCoachAi

@Suite("ClockSync")
struct ClockSyncTests {

    @Test("start captures the wall/uptime anchor pair verbatim")
    func startCapturesAnchor() {
        let clock = ClockSync.start(now: { (wall: 1_700_000_000.25, uptime: 12_345.5) })
        #expect(clock.anchorWallEpoch == 1_700_000_000.25)
        #expect(clock.anchorUptime == 12_345.5)
    }

    @Test("motion timestamp maps exactly onto the session clock")
    func motionMappingExact() {
        let clock = ClockSync.start(now: { (wall: 1_000_000.0, uptime: 5_000.0) })
        // motion.timestamp is uptime-domain, so sessionT = timestamp − anchorUptime exactly.
        #expect(clock.sessionTimeForMotion(motionTimestamp: 5_000.0) == 0.0)
        #expect(clock.sessionTimeForMotion(motionTimestamp: 5_003.5) == 3.5)
        #expect(clock.sessionTimeForMotion(motionTimestamp: 5_123.25) == 123.25)
    }

    @Test("GPS mapping subtracts fix age from the uptime-based session time")
    func gpsSubtractsFixAge() {
        let clock = ClockSync.start(now: { (wall: 1_000_000.0, uptime: 5_000.0) })
        // (arrivalUptime − anchorUptime) − fixAge = (5012 − 5000) − 0.25 = 11.75
        #expect(clock.sessionTimeForGPS(arrivalUptime: 5_012.0, fixAge: 0.25) == 11.75)
        // A zero-age fix reduces to the pure uptime delta.
        #expect(clock.sessionTimeForGPS(arrivalUptime: 5_008.0, fixAge: 0.0) == 8.0)
    }

    @Test("GPS session time is invariant to a wall-clock step")
    func gpsRobustToWallStep() {
        let clock = ClockSync.start(now: { (wall: 1_000_000.0, uptime: 5_000.0) })
        let arrivalUptime = 5_012.0

        // Scenario A — no clock step. Fix taken 0.25 s before delivery:
        // at arrival Date() = 1_000_012.0, fix.timestamp = 1_000_011.75 → fixAge = 0.25.
        let fixAgeNoStep = 1_000_012.0 - 1_000_011.75
        let sessionTimeNoStep = clock.sessionTimeForGPS(arrivalUptime: arrivalUptime, fixAge: fixAgeNoStep)

        // Scenario B — NTP steps the wall clock +3600 s before this fix arrives.
        // Date() AND the fix's own wall timestamp are both stamped by the stepped clock,
        // so their difference (fixAge) is unchanged; uptime never steps.
        let step = 3_600.0
        let fixAgeAfterStep = (1_000_012.0 + step) - (1_000_011.75 + step)
        let sessionTimeAfterStep = clock.sessionTimeForGPS(arrivalUptime: arrivalUptime, fixAge: fixAgeAfterStep)

        #expect(sessionTimeNoStep == 11.75)
        // The wall step cancels inside fixAge and uptime is untouched → session time is identical.
        #expect(sessionTimeAfterStep == sessionTimeNoStep)
    }

    @Test("reanchor records carry the injected clock values")
    func reanchorCarriesValues() {
        let clock = ClockSync.start(now: { (wall: 1_000_000.0, uptime: 5_000.0) })
        let record = clock.reanchor(now: { (wall: 1_000_030.5, uptime: 5_030.5) })
        #expect(record == ReanchorRecord(wallEpoch: 1_000_030.5, uptime: 5_030.5))
    }
}
```

- [ ] **Step 2: Run test to verify it fails**
Run: `xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/ClockSyncTests`
Expected: FAIL — `ClockSync` type not defined; the test target does not compile (`cannot find 'ClockSync' in scope`).

- [ ] **Step 3: Write minimal implementation**

Create `lapCoachAi/Telemetry/ClockSync.swift`:
```swift
//
//  ClockSync.swift
//  lapCoachAi
//
//  One monotonic session clock. Captures the wall/uptime anchor at session start
//  and maps every sensor's timestamps onto session-relative seconds. See design
//  spec §6.2. Pure value type — clock reads are injected so it is fully testable.
//

import Foundation

/// Immutable anchor that maps sensor timestamps onto a single monotonic session
/// clock where t = 0 is the moment recording started.
///
/// - `anchorWallEpoch` is `Date().timeIntervalSince1970` at t = 0 — the wall-time
///   anchor future video sync aligns against, stored in the header and on `LapSession`.
/// - `anchorUptime` is `ProcessInfo.systemUptime` at t = 0 — the monotonic anchor all
///   session times are derived from.
///
/// Session time is always `uptime − anchorUptime`, so it is immune to wall-clock
/// (NTP / user) steps. GPS fixes carry a wall-clock `location.timestamp`; they are
/// corrected for delivery latency via `fixAge` but stay grounded on the uptime axis.
struct ClockSync: Equatable {
    let anchorWallEpoch: Double
    let anchorUptime: Double

    init(anchorWallEpoch: Double, anchorUptime: Double) {
        self.anchorWallEpoch = anchorWallEpoch
        self.anchorUptime = anchorUptime
    }

    /// Captures the anchor pair at session start. Inject `now` in tests; in production
    /// pass `{ (Date().timeIntervalSince1970, ProcessInfo.processInfo.systemUptime) }`.
    static func start(now: () -> (wall: Double, uptime: Double)) -> ClockSync {
        let anchor = now()
        return ClockSync(anchorWallEpoch: anchor.wall, anchorUptime: anchor.uptime)
    }

    /// `CMDeviceMotion.timestamp` is boot-relative (uptime domain), so the session
    /// time is a direct subtraction of the anchor.
    func sessionTimeForMotion(motionTimestamp: Double) -> SessionTime {
        motionTimestamp - anchorUptime
    }

    /// A GPS fix is stamped with `arrivalUptime` on delivery; `fixAge`
    /// (`Date().timeIntervalSince1970 − location.timestamp` measured at arrival) removes
    /// the delivery latency. The result rides the monotonic session clock and is robust
    /// to wall-clock steps: a step cancels inside `fixAge` and uptime never steps.
    func sessionTimeForGPS(arrivalUptime: Double, fixAge: Double) -> SessionTime {
        (arrivalUptime - anchorUptime) - fixAge
    }

    /// Snapshot of the current wall/uptime pair, written to the `.lct` blob every ~30 s
    /// so offline tooling can reconstruct the wall↔uptime relationship piecewise.
    func reanchor(now: () -> (wall: Double, uptime: Double)) -> ReanchorRecord {
        let sample = now()
        return ReanchorRecord(wallEpoch: sample.wall, uptime: sample.uptime)
    }
}
```

- [ ] **Step 4: Run test to verify it passes**
Run: `xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/ClockSyncTests`
Expected: PASS — all 5 tests in `ClockSyncTests` pass.

- [ ] **Step 5: Write the failing test**

Append this second suite to `lapCoachAiTests/ClockSyncTests.swift` (below the existing `ClockSyncTests` struct). It documents how offline tooling separates a wall-clock step from a delivery gap using consecutive reanchor records:
```swift
@Suite("ClockSync reanchor classification")
struct ReanchorClassificationTests {

    @Test("stable interval: wall and uptime advance together at nominal cadence")
    func classifyStable() {
        // Both axes advance the nominal ~30 s in lockstep → nothing to correct.
        let a = ReanchorRecord(wallEpoch: 1_000_000.0, uptime: 5_000.0)
        let b = ReanchorRecord(wallEpoch: 1_000_030.0, uptime: 5_030.0)
        #expect(ClockSync.classifyReanchorInterval(from: a, to: b) == .stable)
    }

    @Test("wall step forward: clock jumps while uptime stays continuous")
    func classifyWallStepForward() {
        // uptime advances the nominal +30 s; wall jumps an extra hour (NTP correction).
        let a = ReanchorRecord(wallEpoch: 1_000_000.0, uptime: 5_000.0)
        let b = ReanchorRecord(wallEpoch: 1_003_630.0, uptime: 5_030.0) // +3630 wall, +30 uptime
        #expect(ClockSync.classifyReanchorInterval(from: a, to: b) == .wallStep(seconds: 3_600.0))
    }

    @Test("wall step backward is reported with a negative magnitude")
    func classifyWallStepBackward() {
        // Wall goes BACK 30 s while uptime advances +30 s → signed step of −60 s.
        let a = ReanchorRecord(wallEpoch: 1_000_000.0, uptime: 5_000.0)
        let b = ReanchorRecord(wallEpoch: 999_970.0, uptime: 5_030.0)
        #expect(ClockSync.classifyReanchorInterval(from: a, to: b) == .wallStep(seconds: -60.0))
    }

    @Test("delivery gap: both axes jump together because records stalled")
    func classifyDeliveryGap() {
        // App suspended ~5 min: wall and uptime both advance ~300 s with no divergence,
        // but the record cadence far exceeds nominal → a gap to mask, not a clock step.
        let a = ReanchorRecord(wallEpoch: 1_000_000.0, uptime: 5_000.0)
        let b = ReanchorRecord(wallEpoch: 1_000_300.0, uptime: 5_300.0)
        #expect(ClockSync.classifyReanchorInterval(from: a, to: b) == .deliveryGap(seconds: 300.0))
    }

    @Test("a wall step is not misread as a gap even when the interval is long")
    func wallStepDominatesOverGap() {
        // Long interval AND a divergence: the divergence (wall step) is the correct diagnosis,
        // because session time / laps live on the uptime axis and are unaffected.
        let a = ReanchorRecord(wallEpoch: 1_000_000.0, uptime: 5_000.0)
        let b = ReanchorRecord(wallEpoch: 1_004_300.0, uptime: 5_300.0) // +4300 wall, +300 uptime
        #expect(ClockSync.classifyReanchorInterval(from: a, to: b) == .wallStep(seconds: 4_000.0))
    }
}
```

- [ ] **Step 6: Run test to verify it fails**
Run: `xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/ReanchorClassificationTests`
Expected: FAIL — `classifyReanchorInterval`/`ReanchorInterval` not defined; the test target does not compile (`type 'ClockSync' has no member 'classifyReanchorInterval'`).

- [ ] **Step 7: Write minimal implementation**

Append this extension to `lapCoachAi/Telemetry/ClockSync.swift` (below the `ClockSync` struct):
```swift
extension ClockSync {

    /// What happened on the session's time axis between two consecutive reanchor records.
    enum ReanchorInterval: Equatable {
        /// Wall and uptime advanced together at the nominal cadence — nothing to correct.
        case stable
        /// The wall clock (NTP / user) jumped while uptime stayed continuous. `seconds` is
        /// the signed step magnitude. Session time is uptime-derived, so recorded laps are
        /// unaffected; only the wall↔uptime mapping for video sync is re-fit past this point.
        case wallStep(seconds: Double)
        /// Both axes advanced together but the record cadence stalled far beyond nominal —
        /// the app was suspended / sensor delivery paused. `seconds` is the gap length on the
        /// monotonic uptime axis; downstream masks this window rather than re-fitting.
        case deliveryGap(seconds: Double)
    }

    /// Offline reconstruction step. Replaying the reanchor stream, each adjacent pair is
    /// classified so a wall-clock STEP (uptime continuous, wall diverges) is separated from a
    /// DELIVERY GAP (both axes jump together because records stalled). The distinction matters:
    /// a wall step leaves session time and lap times correct — they live on the uptime axis —
    /// and only re-fits the wall mapping; a delivery gap is missing data to be masked.
    ///
    /// - Parameters:
    ///   - earlier / later: consecutive reanchor records in write order.
    ///   - nominalInterval: the writer's reanchor cadence (~30 s).
    ///   - tolerance: max wall/uptime divergence still treated as stable (drift slack, seconds).
    static func classifyReanchorInterval(from earlier: ReanchorRecord,
                                         to later: ReanchorRecord,
                                         nominalInterval: Double = 30,
                                         tolerance: Double = 0.5) -> ReanchorInterval {
        let wallDelta = later.wallEpoch - earlier.wallEpoch
        let uptimeDelta = later.uptime - earlier.uptime
        let stepMagnitude = wallDelta - uptimeDelta
        // Divergence between the axes is a wall-clock step regardless of interval length.
        if abs(stepMagnitude) > tolerance {
            return .wallStep(seconds: stepMagnitude)
        }
        // Axes tracked, but the cadence stalled well beyond nominal → a delivery gap.
        if uptimeDelta > nominalInterval * 2 {
            return .deliveryGap(seconds: uptimeDelta)
        }
        return .stable
    }
}
```

- [ ] **Step 8: Run test to verify it passes**
Run: `xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/ReanchorClassificationTests`
Expected: PASS — all 5 tests in `ReanchorClassificationTests` pass.

- [ ] **Step 9: Commit**
```bash
git add lapCoachAi/Telemetry/ClockSync.swift lapCoachAiTests/ClockSyncTests.swift && git commit -m "feat(recording): add ClockSync monotonic session clock with reanchor classification"
```


### Task 7: LapTimingEngine (line-crossing lap detection)

**Files:**
- Create: `lapCoachAi/Telemetry/LapTimingEngine.swift` (defines `GateLine`, `LapCrossing`, and `LapTimingEngine`)
- Test: `lapCoachAiTests/LapTimingEngineTests.swift`

**Interfaces:**
- Consumes (from Task 3, same module — no import beyond Foundation):
  - `typealias SessionTime = Double`
  - `struct GPSSample: Equatable { var t: SessionTime; var latitude: Double; var longitude: Double; var altitude: Double; var speed: Double; var speedAccuracy: Double; var course: Double; var courseAccuracy: Double; var horizontalAccuracy: Double; var verticalAccuracy: Double }`
- Produces (relied on by Task 8 `TrackStore.startFinishGate(for:) -> GateLine?`, Task 12 `RecordingCoordinator`, and `SessionRecoveryService`):
  - `struct GateLine: Equatable { var aLat: Double; var aLon: Double; var bLat: Double; var bLon: Double; var expectedBearing: Double }`
  - `struct LapCrossing: Equatable { var sessionTime: SessionTime; var lapNumber: Int; var isOutLap: Bool }`
  - `struct LapTimingEngine { init(gate: GateLine, minLapTime: TimeInterval = 10, minLapDistance: Double = 100, accuracyThreshold: Double = 15, degradedAfter: TimeInterval = 180, degradedThreshold: Double = 20); mutating func ingest(_ fix: GPSSample) -> LapCrossing?; var isArmed: Bool { get }; var currentLapNumber: Int { get }; var isDegraded: Bool { get } }`

---

- [ ] **Step 1: Write the failing tests (cycle 1 — geometry, state machine, interpolation, debounce)**

Create `lapCoachAiTests/LapTimingEngineTests.swift`. Every fix is built by hand in a local ENU (east/north metres) frame that round-trips exactly through the engine's projection, so crossing times are analytically known.

```swift
// LapTimingEngineTests.swift
// LapCoachAI - Golden synthetic fix streams proving line-crossing timing correctness.

import Testing
import Foundation
@testable import lapCoachAi

// MARK: - Synthetic-stream helpers (local ENU frame → lat/lon)

private let kOriginLat = 25.0500
private let kOriginLon = 55.2416
private let kEarthRadius = 6_371_000.0

/// Convert east/north metres about the origin into a (lat, lon) pair.
/// The engine projects about the gate midpoint, which for the gate below sits
/// exactly on the origin, so a fix built here re-projects to (e, n) to full precision.
private func enuCoord(e: Double, n: Double) -> (lat: Double, lon: Double) {
    let lat = kOriginLat + (n / kEarthRadius) * 180 / .pi
    let lon = kOriginLon + (e / (kEarthRadius * cos(kOriginLat * .pi / 180))) * 180 / .pi
    return (lat, lon)
}

private func fix(t: Double, e: Double, n: Double, speed: Double = 10, hAcc: Double = 5) -> GPSSample {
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
        horizontalAccuracy: hAcc,
        verticalAccuracy: 5
    )
}

/// Start/finish line 20 m wide, perpendicular to due-north travel (expectedBearing = 0°).
private func startFinishGate() -> GateLine {
    let a = enuCoord(e: -10, n: 0)
    let b = enuCoord(e:  10, n: 0)
    return GateLine(aLat: a.lat, aLon: a.lon, bLat: b.lat, bLon: b.lon, expectedBearing: 0)
}

@Suite struct LapTimingEngineTests {

    // (1) Clean out-lap + three flying laps: crossings 1,2,3 close laps 1,2,3.
    @Test func cleanThreeLapRunYieldsLapsOneTwoThree() throws {
        var engine = LapTimingEngine(gate: startFinishGate())

        var fixes: [GPSSample] = []
        func straddle(_ c: Double) {                       // northbound crossing centred at time c
            fixes.append(fix(t: c - 0.5, e: 0, n: -5, speed: 10))
            fixes.append(fix(t: c + 0.5, e: 0, n:  5, speed: 10))
        }
        func returnLoop(after c: Double, before next: Double) {   // route back without re-crossing the gate
            let start = c + 0.5
            let span = (next - 0.5) - start
            fixes.append(fix(t: start + span * 0.2, e:  0, n: 120, speed: 15))
            fixes.append(fix(t: start + span * 0.4, e: 60, n: 120, speed: 15))
            fixes.append(fix(t: start + span * 0.6, e: 60, n: -20, speed: 15))
            fixes.append(fix(t: start + span * 0.8, e:  0, n: -20, speed: 15))
        }

        fixes.append(fix(t: 3.0, e: 0, n: -20, speed: 10))   // out-lap approach from the pit
        straddle(5.0)
        returnLoop(after: 5.0, before: 25.0)
        straddle(25.0)
        returnLoop(after: 25.0, before: 45.0)
        straddle(45.0)
        returnLoop(after: 45.0, before: 65.0)
        straddle(65.0)

        var crossings: [LapCrossing] = []
        for f in fixes { if let c = engine.ingest(f) { crossings.append(c) } }

        #expect(crossings.count == 4)

        #expect(crossings[0].lapNumber == 0)
        #expect(crossings[0].isOutLap == true)
        #expect(abs(crossings[0].sessionTime - 5.0) < 0.05)

        #expect(crossings[1].lapNumber == 1 && crossings[1].isOutLap == false)
        #expect(abs(crossings[1].sessionTime - 25.0) < 0.05)
        #expect(crossings[2].lapNumber == 2 && crossings[2].isOutLap == false)
        #expect(abs(crossings[2].sessionTime - 45.0) < 0.05)
        #expect(crossings[3].lapNumber == 3 && crossings[3].isOutLap == false)
        #expect(abs(crossings[3].sessionTime - 65.0) < 0.05)

        // currentLapNumber == crossingCount: after 4 crossings (out-lap + laps 1–3),
        // lap 4 is now in progress. See test (6) which pins the same == crossingCount contract.
        #expect(engine.currentLapNumber == 4)
        #expect(engine.isArmed == false)
        #expect(engine.isDegraded == false)
    }

    // (2) The out-lap is tagged isOutLap / lapNumber 0 and excluded from the real laps.
    @Test func outLapIsTaggedAndExcluded() throws {
        var engine = LapTimingEngine(gate: startFinishGate())
        #expect(engine.isArmed == true)
        #expect(engine.currentLapNumber == 0)

        var fixes: [GPSSample] = []
        func straddle(_ c: Double) {
            fixes.append(fix(t: c - 0.5, e: 0, n: -5, speed: 10))
            fixes.append(fix(t: c + 0.5, e: 0, n:  5, speed: 10))
        }
        fixes.append(fix(t: 3.0, e: 0, n: -20, speed: 10))
        straddle(5.0)
        fixes.append(fix(t: 9.0,  e:  0, n: 120, speed: 15))
        fixes.append(fix(t: 13.0, e: 60, n: 120, speed: 15))
        fixes.append(fix(t: 17.0, e: 60, n: -20, speed: 15))
        fixes.append(fix(t: 21.0, e:  0, n: -20, speed: 15))
        straddle(25.0)

        var crossings: [LapCrossing] = []
        for f in fixes { if let c = engine.ingest(f) { crossings.append(c) } }

        #expect(crossings.count == 2)
        #expect(crossings[0].isOutLap == true)
        #expect(crossings[0].lapNumber == 0)
        #expect(crossings[1].isOutLap == false)
        #expect(crossings[1].lapNumber == 1)

        let realLaps = crossings.filter { !$0.isOutLap }.map { $0.lapNumber }
        #expect(realLaps == [1])
        #expect(engine.isArmed == false)
    }

    // (3) A single fix pair straddling the line across a 2 s gap detects one crossing,
    //     with the time refined by the constant-acceleration model (not naive linear).
    @Test func straddlingPairWithGapDetectsOneInterpolatedCrossing() throws {
        var engine = LapTimingEngine(gate: startFinishGate())
        let fixes: [GPSSample] = [
            fix(t: 8,  e: 0, n: -40, speed: 10),
            fix(t: 10, e: 0, n: -10, speed: 10),   // 2 s gap; accelerates 10 → 30 m/s over the segment
            fix(t: 12, e: 0, n:  30, speed: 30)
        ]
        var crossings: [LapCrossing] = []
        for f in fixes { if let c = engine.ingest(f) { crossings.append(c) } }

        #expect(crossings.count == 1)
        let c = try #require(crossings.first)
        #expect(c.lapNumber == 0)
        #expect(c.isOutLap == true)
        // s = 0.25 (line is 10 m into the 40 m segment). With a = 10 m/s², D = 40 m:
        // τ = (−v1 + √(v1² + 2·a·s·D)) / a = (−10 + √300)/10 = −1 + √3 ≈ 0.7320508.
        #expect(abs(c.sessionTime - 10.7320508) < 0.01)
        // Provably NOT the linear estimate (10 + 0.25·2 = 10.5).
        #expect(abs(c.sessionTime - 10.5) > 0.1)
    }

    // (4) GPS jitter that re-touches near the line without ever crossing it produces no lap.
    @Test func gpsJitterNearLineDoesNotProduceALap() throws {
        var engine = LapTimingEngine(gate: startFinishGate())
        let fixes: [GPSSample] = [
            fix(t: 1, e:  0.0, n: -2.0, speed: 6),
            fix(t: 2, e:  1.5, n: -0.5, speed: 6),
            fix(t: 3, e: -1.0, n: -1.5, speed: 6),
            fix(t: 4, e:  1.0, n: -0.5, speed: 6),
            fix(t: 5, e:  0.0, n: -2.5, speed: 6)
        ]
        var crossings: [LapCrossing] = []
        for f in fixes { if let c = engine.ingest(f) { crossings.append(c) } }

        #expect(crossings.isEmpty)
        #expect(engine.isArmed == true)
        #expect(engine.currentLapNumber == 0)
    }

    // (5) A geometric crossing in the reverse direction (heading south) is rejected.
    @Test func reverseDirectionCrossingIsRejected() throws {
        var engine = LapTimingEngine(gate: startFinishGate())
        let fixes: [GPSSample] = [
            fix(t: 1, e: 0, n:  20, speed: 10),
            fix(t: 2, e: 0, n:   5, speed: 10),
            fix(t: 3, e: 0, n:  -5, speed: 10)   // crosses the line, but bearing 180° vs expected 0°
        ]
        var crossings: [LapCrossing] = []
        for f in fixes { if let c = engine.ingest(f) { crossings.append(c) } }

        #expect(crossings.isEmpty)
        #expect(engine.isArmed == true)
    }

    // (6) A second valid crossing < minLapTime after the first is rejected by debounce.
    @Test func debounceRejectsSecondCrossingWithinMinLapTime() throws {
        var engine = LapTimingEngine(gate: startFinishGate())
        var fixes: [GPSSample] = []
        // out-lap approach + first (accepted) northbound crossing at t = 5.0
        fixes.append(fix(t: 3.0, e: 0, n: -20, speed: 10))
        fixes.append(fix(t: 4.5, e: 0, n:  -5, speed: 10))
        fixes.append(fix(t: 5.5, e: 0, n:   5, speed: 10))
        // tight loop back to a SECOND northbound crossing only ~3.5 s / ~60 m later
        fixes.append(fix(t: 6.0, e: 20, n:   5, speed: 10))
        fixes.append(fix(t: 7.0, e: 20, n:  -5, speed: 10))
        fixes.append(fix(t: 8.0, e:  0, n:  -5, speed: 10))
        fixes.append(fix(t: 9.0, e:  0, n:   5, speed: 10))   // crossing at ~8.5 s — must be debounced away

        var crossings: [LapCrossing] = []
        for f in fixes { if let c = engine.ingest(f) { crossings.append(c) } }

        #expect(crossings.count == 1)
        #expect(crossings[0].lapNumber == 0)
        #expect(abs(crossings[0].sessionTime - 5.0) < 0.05)
        #expect(engine.currentLapNumber == 1)   // only the out-lap has closed
    }
}
```

- [ ] **Step 2: Run tests to verify they fail**
Run: `xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/LapTimingEngineTests/cleanThreeLapRunYieldsLapsOneTwoThree`
Expected: FAIL — does not compile: `GateLine`, `LapCrossing`, and `LapTimingEngine` are not defined yet.

- [ ] **Step 3: Write minimal implementation (cycle 1 — no degraded fallback)**

Create `lapCoachAi/Telemetry/LapTimingEngine.swift`:

```swift
// LapTimingEngine.swift
// LapCoachAI - Pure line-crossing lap detection (Foundation only).
// One value type over (fix stream, gate): unit-tested against synthetic streams and
// re-run by SessionRecoveryService over a stored blob to rebuild laps after a crash.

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
    private let gateA: Vec2
    private let gateB: Vec2

    // Mutable state
    private var prevFix: GPSSample?
    private var lastCrossingT: SessionTime?
    private var distanceSinceCrossing: Double = 0
    private var crossingCount: Int = 0

    // Read-only state
    var isArmed: Bool { crossingCount == 0 }
    var currentLapNumber: Int { crossingCount }
    var isDegraded: Bool { false }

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
        self.gateA = LapTimingEngine.project(lat: gate.aLat, lon: gate.aLon,
                                             midLat: mLat, midLon: mLon, cosMidLat: cLat)
        self.gateB = LapTimingEngine.project(lat: gate.bLat, lon: gate.bLon,
                                             midLat: mLat, midLon: mLon, cosMidLat: cLat)
    }

    /// Feed each structurally-valid fix in time order. Returns a crossing when one is accepted.
    mutating func ingest(_ fix: GPSSample) -> LapCrossing? {
        guard let prev = prevFix else {
            prevFix = fix
            return nil
        }
        let dt = fix.t - prev.t
        guard dt > 0 else { return nil }   // out-of-order / duplicate timestamp: ignore, keep prev

        let p1 = project(lat: prev.latitude, lon: prev.longitude)
        let p2 = project(lat: fix.latitude, lon: fix.longitude)
        let segDx = p2.x - p1.x
        let segDy = p2.y - p1.y
        let segLen = (segDx * segDx + segDy * segDy).squareRoot()

        defer { prevFix = fix }

        guard let s = intersectionParameter(p1: p1, p2: p2) else {
            distanceSinceCrossing += segLen
            return nil
        }

        // Acceptance gates (§6.1): accuracy, speed, direction, debounce.
        let accOK = prev.horizontalAccuracy > 0 && prev.horizontalAccuracy <= accuracyThreshold
            && fix.horizontalAccuracy > 0 && fix.horizontalAccuracy <= accuracyThreshold
        let speedOK = (segLen / dt) > minCrossingSpeed
        let moveBearing = bearing(east: segDx, north: segDy)
        let dirOK = angularDifference(moveBearing, gate.expectedBearing) <= maxBearingDelta

        let tCross = crossingTime(t1: prev.t, t2: fix.t, s: s, v1: prev.speed, v2: fix.speed)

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

    // MARK: - Geometry

    private struct Vec2 { var x: Double; var y: Double }   // x = east metres, y = north metres
    private static let earthRadius = 6_371_000.0

    private static func project(lat: Double, lon: Double,
                                midLat: Double, midLon: Double, cosMidLat: Double) -> Vec2 {
        let dLat = (lat - midLat) * .pi / 180
        let dLon = (lon - midLon) * .pi / 180
        return Vec2(x: dLon * cosMidLat * earthRadius, y: dLat * earthRadius)
    }

    private func project(lat: Double, lon: Double) -> Vec2 {
        LapTimingEngine.project(lat: lat, lon: lon, midLat: midLat, midLon: midLon, cosMidLat: cosMidLat)
    }

    /// Parameter s ∈ [0,1] along P1→P2 where it crosses gate segment A–B, or nil if no crossing.
    private func intersectionParameter(p1: Vec2, p2: Vec2) -> Double? {
        let r = Vec2(x: p2.x - p1.x, y: p2.y - p1.y)          // fix segment direction
        let sv = Vec2(x: gateB.x - gateA.x, y: gateB.y - gateA.y)  // gate segment direction
        let denom = r.x * sv.y - r.y * sv.x
        guard abs(denom) > 1e-9 else { return nil }           // parallel / zero-length
        let qpx = gateA.x - p1.x
        let qpy = gateA.y - p1.y
        let s = (qpx * sv.y - qpy * sv.x) / denom             // along the fix segment
        let u = (qpx * r.y - qpy * r.x) / denom               // along the gate segment
        guard s >= 0, s <= 1, u >= 0, u <= 1 else { return nil }
        return s
    }

    /// Compass bearing (0° = north, clockwise) of an east/north movement vector.
    private func bearing(east: Double, north: Double) -> Double {
        var deg = atan2(east, north) * 180 / .pi
        if deg < 0 { deg += 360 }
        return deg
    }

    /// Smallest absolute angular difference between two bearings, in [0, 180].
    private func angularDifference(_ a: Double, _ b: Double) -> Double {
        var d = abs(a - b).truncatingRemainder(dividingBy: 360)
        if d > 180 { d = 360 - d }
        return d
    }

    /// Crossing time: linear in the intersection parameter, refined with a constant-acceleration
    /// model from v1,v2 when both speeds are valid. Falls back to linear otherwise.
    private func crossingTime(t1: SessionTime, t2: SessionTime, s: Double, v1: Double, v2: Double) -> SessionTime {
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
}
```

- [ ] **Step 4: Run tests to verify they pass**
Run: `xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/LapTimingEngineTests`
Expected: PASS — all six cycle-1 tests green.

- [ ] **Step 5: Commit**
```bash
git add lapCoachAi/Telemetry/LapTimingEngine.swift lapCoachAiTests/LapTimingEngineTests.swift && git commit -m "feat(recording): line-crossing lap timing engine with interpolation"
```

- [ ] **Step 6: Write the failing test (cycle 2 — degraded-accuracy fallback)**

Append this test to `lapCoachAiTests/LapTimingEngineTests.swift`, inside the `LapTimingEngineTests` suite (before its closing `}`):

```swift
    // (7) After degradedAfter seconds with no crossing, the accuracy gate widens to
    //     degradedThreshold; an 18 m crossing rejected early is then accepted.
    @Test func degradedFallbackEngagesAfter180sAndDetectsAt18m() throws {
        var engine = LapTimingEngine(gate: startFinishGate(),
                                     minLapTime: 10, minLapDistance: 100,
                                     accuracyThreshold: 15, degradedAfter: 180, degradedThreshold: 20)

        // Phase 1: an 18 m crossing before 180 s is rejected on the tight 15 m gate.
        let early: [GPSSample] = [
            fix(t: 2,    e: 0, n: -20, hAcc: 18),
            fix(t: 29.5, e: 0, n:  -5, hAcc: 18),
            fix(t: 30.5, e: 0, n:   5, hAcc: 18)   // geometric crossing, but 18 > 15 → rejected
        ]
        var crossings: [LapCrossing] = []
        for f in early { if let c = engine.ingest(f) { crossings.append(c) } }
        #expect(crossings.isEmpty)
        #expect(engine.isDegraded == false)

        // Phase 2: no crossing for > 180 s widens the gate; the 18 m crossing is accepted.
        let late: [GPSSample] = [
            fix(t: 60,    e:  0, n: 100, hAcc: 18),
            fix(t: 120,   e:  0, n: 100, hAcc: 18),
            fix(t: 180,   e:  0, n: 100, hAcc: 18),
            fix(t: 181,   e: 60, n: 100, hAcc: 18),
            fix(t: 182,   e: 60, n: -20, hAcc: 18),   // fix.t − firstFixT = 180 → latch engages
            fix(t: 183,   e:  0, n: -20, hAcc: 18),
            fix(t: 189.5, e:  0, n:  -5, hAcc: 18),
            fix(t: 190.5, e:  0, n:   5, hAcc: 18)     // northbound crossing at t = 190.0
        ]
        for f in late { if let c = engine.ingest(f) { crossings.append(c) } }

        #expect(engine.isDegraded == true)
        #expect(crossings.count == 1)
        let c = try #require(crossings.first)
        #expect(c.lapNumber == 0)
        #expect(c.isOutLap == true)
        #expect(abs(c.sessionTime - 190.0) < 0.05)
    }
```

- [ ] **Step 7: Run the test to verify it fails**
Run: `xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/LapTimingEngineTests/degradedFallbackEngagesAfter180sAndDetectsAt18m`
Expected: FAIL — `isDegraded` is hardcoded `false` and the accuracy gate never widens, so the 18 m crossing is rejected: `crossings` is empty (`count == 1` and `isDegraded == true` both fail).

- [ ] **Step 8: Write minimal implementation (add the degraded latch)**

Replace the full contents of `lapCoachAi/Telemetry/LapTimingEngine.swift` with the final version (adds `firstFixT` + `degradedEngaged` state, a real `isDegraded`, and the widened-threshold accuracy gate):

```swift
// LapTimingEngine.swift
// LapCoachAI - Pure line-crossing lap detection (Foundation only).
// One value type over (fix stream, gate): unit-tested against synthetic streams and
// re-run by SessionRecoveryService over a stored blob to rebuild laps after a crash.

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
    private let gateA: Vec2
    private let gateB: Vec2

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
        self.gateA = LapTimingEngine.project(lat: gate.aLat, lon: gate.aLon,
                                             midLat: mLat, midLon: mLon, cosMidLat: cLat)
        self.gateB = LapTimingEngine.project(lat: gate.bLat, lon: gate.bLon,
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

        let p1 = project(lat: prev.latitude, lon: prev.longitude)
        let p2 = project(lat: fix.latitude, lon: fix.longitude)
        let segDx = p2.x - p1.x
        let segDy = p2.y - p1.y
        let segLen = (segDx * segDx + segDy * segDy).squareRoot()

        defer { prevFix = fix }

        guard let s = intersectionParameter(p1: p1, p2: p2) else {
            distanceSinceCrossing += segLen
            return nil
        }

        // Acceptance gates (§6.1): accuracy (possibly widened), speed, direction, debounce.
        let accOK = prev.horizontalAccuracy > 0 && prev.horizontalAccuracy <= threshold
            && fix.horizontalAccuracy > 0 && fix.horizontalAccuracy <= threshold
        let speedOK = (segLen / dt) > minCrossingSpeed
        let moveBearing = bearing(east: segDx, north: segDy)
        let dirOK = angularDifference(moveBearing, gate.expectedBearing) <= maxBearingDelta

        let tCross = crossingTime(t1: prev.t, t2: fix.t, s: s, v1: prev.speed, v2: fix.speed)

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

    // MARK: - Geometry

    private struct Vec2 { var x: Double; var y: Double }   // x = east metres, y = north metres
    private static let earthRadius = 6_371_000.0

    private static func project(lat: Double, lon: Double,
                                midLat: Double, midLon: Double, cosMidLat: Double) -> Vec2 {
        let dLat = (lat - midLat) * .pi / 180
        let dLon = (lon - midLon) * .pi / 180
        return Vec2(x: dLon * cosMidLat * earthRadius, y: dLat * earthRadius)
    }

    private func project(lat: Double, lon: Double) -> Vec2 {
        LapTimingEngine.project(lat: lat, lon: lon, midLat: midLat, midLon: midLon, cosMidLat: cosMidLat)
    }

    /// Parameter s ∈ [0,1] along P1→P2 where it crosses gate segment A–B, or nil if no crossing.
    private func intersectionParameter(p1: Vec2, p2: Vec2) -> Double? {
        let r = Vec2(x: p2.x - p1.x, y: p2.y - p1.y)          // fix segment direction
        let sv = Vec2(x: gateB.x - gateA.x, y: gateB.y - gateA.y)  // gate segment direction
        let denom = r.x * sv.y - r.y * sv.x
        guard abs(denom) > 1e-9 else { return nil }           // parallel / zero-length
        let qpx = gateA.x - p1.x
        let qpy = gateA.y - p1.y
        let s = (qpx * sv.y - qpy * sv.x) / denom             // along the fix segment
        let u = (qpx * r.y - qpy * r.x) / denom               // along the gate segment
        guard s >= 0, s <= 1, u >= 0, u <= 1 else { return nil }
        return s
    }

    /// Compass bearing (0° = north, clockwise) of an east/north movement vector.
    private func bearing(east: Double, north: Double) -> Double {
        var deg = atan2(east, north) * 180 / .pi
        if deg < 0 { deg += 360 }
        return deg
    }

    /// Smallest absolute angular difference between two bearings, in [0, 180].
    private func angularDifference(_ a: Double, _ b: Double) -> Double {
        var d = abs(a - b).truncatingRemainder(dividingBy: 360)
        if d > 180 { d = 360 - d }
        return d
    }

    /// Crossing time: linear in the intersection parameter, refined with a constant-acceleration
    /// model from v1,v2 when both speeds are valid. Falls back to linear otherwise.
    private func crossingTime(t1: SessionTime, t2: SessionTime, s: Double, v1: Double, v2: Double) -> SessionTime {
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
}
```

- [ ] **Step 9: Run the full suite to verify it passes**
Run: `xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/LapTimingEngineTests`
Expected: PASS — all seven tests green (six cycle-1 tests plus the degraded-fallback test).

- [ ] **Step 10: Commit**
```bash
git add lapCoachAi/Telemetry/LapTimingEngine.swift lapCoachAiTests/LapTimingEngineTests.swift && git commit -m "feat(recording): degraded-accuracy lap-timing fallback"
```


### Task 8: TrackStore (sample seeding + start/finish gate calibration)

**Files:**
- Create: `lapCoachAi/Services/TrackStore.swift`
- Test: `lapCoachAiTests/TrackStoreTests.swift`

**Interfaces:**
- Consumes (from Task 2, `@Model` types — exact initializers this task relies on):
  - `TrackModel(id: UUID = UUID(), name: String, createdAt: Date = .now, userId: String? = nil, legacyStartLat: Double? = nil, legacyStartLon: Double? = nil)` with `var id: UUID`, `var name: String`, `var legacyStartLat: Double?`, `var legacyStartLon: Double?`, `@Relationship(deleteRule: .cascade) var gates: [TrackGate]`
  - `TrackGate(id: UUID = UUID(), kind: Int, orderIndex: Int, aLat: Double, aLon: Double, bLat: Double, bLon: Double, expectedBearing: Double, needsCalibration: Bool)` with mutable `aLat/aLon/bLat/bLon: Double`, `expectedBearing: Double`, `needsCalibration: Bool`, `var track: TrackModel?`
- Consumes (from Task 7, frozen): `struct GateLine: Equatable { var aLat, aLon, bLat, bLon: Double; var expectedBearing: Double }` (memberwise init `GateLine(aLat:aLon:bLat:bLon:expectedBearing:)`)
- Consumes: `ModelContext`, `FetchDescriptor` (SwiftData)
- Produces (frozen — consumed by RecordingCoordinator Task 12 via `startFinishGate(for:)`, by app launch via `seedSampleTracksIfNeeded()`, and by the record/track-settings UI via `calibrateStartFinish(...)`):
```swift
@MainActor final class TrackStore {
    init(context: ModelContext)
    func seedSampleTracksIfNeeded()
    func allTracks() -> [TrackModel]
    func startFinishGate(for trackId: UUID) -> GateLine?
    func calibrateStartFinish(trackId: UUID, crossingLat: Double, crossingLon: Double, courseDegrees: Double, width: Double)
}
```

- [ ] **Step 1: Write the failing test**

Create `lapCoachAiTests/TrackStoreTests.swift`:
```swift
import Testing
import Foundation
import CoreLocation
import SwiftData
@testable import lapCoachAi

@MainActor
@Suite("TrackStore")
struct TrackStoreTests {

    private func makeInMemoryStore() throws -> TrackStore {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: TrackModel.self, TrackGate.self, configurations: config)
        return TrackStore(context: container.mainContext)
    }

    @Test("Seeding is idempotent and the start/finish gate stays hidden until calibrated")
    func seedingIsIdempotentAndGateHiddenUntilCalibrated() throws {
        let store = try makeInMemoryStore()

        store.seedSampleTracksIfNeeded()
        #expect(store.allTracks().count == 4)

        // Second call must not duplicate the seed rows.
        store.seedSampleTracksIfNeeded()
        let tracks = store.allTracks()
        #expect(tracks.count == 4)

        // Provisional gates are uncalibrated, so no GateLine is exposed yet.
        for track in tracks {
            #expect(store.startFinishGate(for: track.id) == nil)
        }

        // Legacy points survive on each row for later calibration/derivation.
        for track in tracks {
            #expect(track.legacyStartLat != nil)
            #expect(track.legacyStartLon != nil)
        }

        let names = Set(tracks.map(\.name))
        #expect(names.contains("ProKart Karachi"))
        #expect(names.contains("Dubai Kartdrome"))
        #expect(names.contains("Bahrain Karting Circuit"))
        #expect(names.contains("Test Track (Current Location)"))
    }
}
```

- [ ] **Step 2: Run test to verify it fails**
Run: `xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/TrackStoreTests/seedingIsIdempotentAndGateHiddenUntilCalibrated`
Expected: FAIL — the test target does not compile (`TrackStore` type is not defined).

- [ ] **Step 3: Write minimal implementation**

Create `lapCoachAi/Services/TrackStore.swift`:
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
}
```

- [ ] **Step 4: Run test to verify it passes**
Run: `xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/TrackStoreTests/seedingIsIdempotentAndGateHiddenUntilCalibrated`
Expected: PASS

- [ ] **Step 5: Write the failing calibration-geometry test**

Add this test method inside the `TrackStoreTests` struct in `lapCoachAiTests/TrackStoreTests.swift` (immediately before the struct's closing brace):
```swift
    @Test("Calibration writes a gate perpendicular to the course and centred on the crossing point")
    func calibrationProducesPerpendicularCentredGate() throws {
        let store = try makeInMemoryStore()
        store.seedSampleTracksIfNeeded()
        let track = try #require(store.allTracks().first)

        let crossingLat = 25.0502
        let crossingLon = 55.2416
        let course = 30.0   // degrees, direction of travel through the line
        let width = 20.0    // metres

        store.calibrateStartFinish(trackId: track.id,
                                   crossingLat: crossingLat, crossingLon: crossingLon,
                                   courseDegrees: course, width: width)

        // A calibrated gate is now exposed.
        let gate = try #require(store.startFinishGate(for: track.id))

        // expectedBearing is exactly the crossing course.
        #expect(abs(gate.expectedBearing - course) < 1e-9)

        // Centred: the midpoint of the two endpoints is the crossing point.
        #expect(abs((gate.aLat + gate.bLat) / 2 - crossingLat) < 1e-9)
        #expect(abs((gate.aLon + gate.bLon) / 2 - crossingLon) < 1e-9)

        // Correct physical width, measured on WGS-84 independently of the projection used to build the line.
        let a = CLLocation(latitude: gate.aLat, longitude: gate.aLon)
        let b = CLLocation(latitude: gate.bLat, longitude: gate.bLon)
        let centre = CLLocation(latitude: crossingLat, longitude: crossingLon)
        #expect(abs(a.distance(from: b) - width) < 0.5)
        #expect(abs(a.distance(from: centre) - width / 2) < 0.5)
        #expect(abs(b.distance(from: centre) - width / 2) < 0.5)

        // Perpendicular: the centre→A vector is orthogonal to the course direction (dot product ≈ 0).
        let east = (gate.aLon - crossingLon) * cos(crossingLat * .pi / 180)
        let north = gate.aLat - crossingLat
        let mag = (east * east + north * north).squareRoot()
        let courseEast = sin(course * .pi / 180)
        let courseNorth = cos(course * .pi / 180)
        let dot = (east / mag) * courseEast + (north / mag) * courseNorth
        #expect(abs(dot) < 0.01)   // within ~0.5° of perpendicular
    }
```

- [ ] **Step 6: Run test to verify it fails**
Run: `xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/TrackStoreTests/calibrationProducesPerpendicularCentredGate`
Expected: FAIL — the test target does not compile (`calibrateStartFinish(trackId:crossingLat:crossingLon:courseDegrees:width:)` is not a member of `TrackStore`).

- [ ] **Step 7: Write minimal implementation**

Add these two methods inside the `TrackStore` class body in `lapCoachAi/Services/TrackStore.swift` (immediately before the class's final closing brace):
```swift
    // MARK: - Calibration

    /// Writes the real start/finish line from a clean drive-through: a `width`-metre gate centred on the
    /// crossing point and perpendicular to `courseDegrees`, and clears the calibration flag.
    func calibrateStartFinish(trackId: UUID,
                              crossingLat: Double,
                              crossingLon: Double,
                              courseDegrees: Double,
                              width: Double) {
        guard let track = track(with: trackId),
              let gate = track.gates.first(where: { $0.kind == 0 }) else { return }
        let ends = Self.gateEndpoints(centerLat: crossingLat,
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

    /// Endpoints of a `width`-metre line centred on `(centerLat, centerLon)` and perpendicular to `courseDegrees`.
    /// Endpoint A lies at bearing `course + 90°`, B at `course − 90°`, each `width/2` metres from the centre,
    /// using the local equirectangular projection of §6.1 (east = R·cosφ·Δλ, north = R·Δφ).
    private static func gateEndpoints(centerLat: Double,
                                      centerLon: Double,
                                      courseDegrees: Double,
                                      width: Double) -> (aLat: Double, aLon: Double, bLat: Double, bLon: Double) {
        let earthRadius = 6_378_137.0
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
```

- [ ] **Step 8: Run test to verify it passes**
Run: `xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/TrackStoreTests`
Expected: PASS (both `seedingIsIdempotentAndGateHiddenUntilCalibrated` and `calibrationProducesPerpendicularCentredGate`)

- [ ] **Step 9: Commit**
```bash
git add lapCoachAi/Services/TrackStore.swift lapCoachAiTests/TrackStoreTests.swift && git commit -m "feat(recording): TrackStore sample seeding and start/finish gate calibration"
```


### Task 9: LocationService (sole CLLocationManager owner)

**Files:**
- Create: `lapCoachAi/Services/LocationService.swift`
- Test: `lapCoachAiTests/LocationServiceTests.swift`
- (Note: the Info.plist `"Location"`→`"location"` fix and the deletion of `Services/GPSService.swift` are separate tasks; this task never crashes regardless, via its plist guard.)

**Interfaces:**
- Consumes:
  - `struct GPSSample` memberwise init `GPSSample(t:latitude:longitude:altitude:speed:speedAccuracy:course:courseAccuracy:horizontalAccuracy:verticalAccuracy:)` and `typealias SessionTime = Double` and `enum TelemetryEventKind` (Task 3, `Telemetry/TelemetryTypes.swift`)
  - `struct ClockSync` — `init(anchorWallEpoch: Double, anchorUptime: Double)`, `func sessionTimeForGPS(arrivalUptime: Double, fixAge: Double) -> SessionTime` (Task 6)
- Produces:
  - `protocol LocationSampleSource: AnyObject { var onSample: ((GPSSample) -> Void)? { get set }; var onEvent: ((TelemetryEventKind) -> Void)? { get set }; var onError: ((String) -> Void)? { get set }; func start(clock: ClockSync); func stop(); func requestAuthorization(); var authorizationStatus: CLAuthorizationStatus { get } }`
  - `final class LocationService: NSObject, LocationSampleSource, CLLocationManagerDelegate`
  - `func bundleHasLocationBackgroundMode(_ plist: [String: Any]) -> Bool`
  - `func makeGPSSample(from location: CLLocation, clock: ClockSync, arrivalUptime: Double, wallNow: Double) -> GPSSample`

- [ ] **Step 1: Write the failing test** (the plist predicate — the exact §3.7 bug: lowercase `"location"` is required, capitalized `"Location"` is silently ignored by iOS)
```swift
//
//  LocationServiceTests.swift
//  lapCoachAiTests
//

import Testing
import Foundation
import CoreLocation
@testable import lapCoachAi

@Suite struct LocationServiceTests {

    @Test func lowercaseLocationModeIsValid() {
        let plist: [String: Any] = ["UIBackgroundModes": ["location"]]
        #expect(bundleHasLocationBackgroundMode(plist) == true)
    }

    @Test func capitalizedLocationModeIsInvalid() {
        // The shipped bug (spec §3.7): iOS ignores the capitalized value entirely.
        let plist: [String: Any] = ["UIBackgroundModes": ["Location"]]
        #expect(bundleHasLocationBackgroundMode(plist) == false)
    }

    @Test func missingBackgroundModesKeyIsInvalid() {
        let plist: [String: Any] = [:]
        #expect(bundleHasLocationBackgroundMode(plist) == false)
    }

    @Test func emptyBackgroundModesIsInvalid() {
        let plist: [String: Any] = ["UIBackgroundModes": [String]()]
        #expect(bundleHasLocationBackgroundMode(plist) == false)
    }

    @Test func locationAlongsideOtherModesIsValid() {
        let plist: [String: Any] = ["UIBackgroundModes": ["audio", "location"]]
        #expect(bundleHasLocationBackgroundMode(plist) == true)
    }
}
```
- [ ] **Step 2: Run test to verify it fails**
Run: `xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/LocationServiceTests`
Expected: FAIL — build error: cannot find `bundleHasLocationBackgroundMode` in scope (function not yet defined).
- [ ] **Step 3: Write minimal implementation** (create the file with just the predicate)
```swift
//
//  LocationService.swift
//  lapCoachAi
//
//  Sole owner of the app's CLLocationManager. See design spec §7.
//

import Foundation
import CoreLocation

/// Pure, unit-testable check: does this Info.plist enable the *location* background
/// mode? iOS requires the exact lowercase string "location"; the capitalized
/// "Location" (the shipped bug, spec §3.7) is silently ignored, so the match is
/// case-sensitive. Setting `allowsBackgroundLocationUpdates = true` without this
/// entry throws `NSInvalidArgumentException`, so `start(clock:)` guards on it.
func bundleHasLocationBackgroundMode(_ plist: [String: Any]) -> Bool {
    guard let modes = plist["UIBackgroundModes"] as? [String] else { return false }
    return modes.contains("location")
}
```
- [ ] **Step 4: Run test to verify it passes**
Run: `xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/LocationServiceTests`
Expected: PASS
- [ ] **Step 5: Commit**
```bash
git add lapCoachAi/Services/LocationService.swift lapCoachAiTests/LocationServiceTests.swift && git commit -m "feat(recording): add location background-mode plist predicate"
```

- [ ] **Step 6: Write the failing test** (the `CLLocation` → `GPSSample` mapping; add this `@Test` to the `LocationServiceTests` suite, before its closing `}`)
```swift
    @Test func mapsCLLocationFieldsAndSessionTime() {
        // Anchor: uptime 100 s, wall 1_000_000 s.
        let clock = ClockSync(anchorWallEpoch: 1_000_000.0, anchorUptime: 100.0)
        let fixTimestamp = Date(timeIntervalSince1970: 1_000_000.0)
        let location = CLLocation(
            coordinate: CLLocationCoordinate2D(latitude: 51.25, longitude: -1.5),
            altitude: 42.0,
            horizontalAccuracy: 5.0,
            verticalAccuracy: 8.0,
            course: 270.0,
            courseAccuracy: 3.0,
            speed: 28.5,
            speedAccuracy: 1.0,
            timestamp: fixTimestamp
        )
        // The fix arrives at uptime 150 s, 0.5 s of wall time after its timestamp.
        let sample = makeGPSSample(from: location, clock: clock,
                                   arrivalUptime: 150.0, wallNow: 1_000_000.5)
        // sessionT = (arrivalUptime − anchorUptime) − fixAge = (150 − 100) − 0.5 = 49.5
        #expect(sample.t == 49.5)
        #expect(sample.latitude == 51.25)
        #expect(sample.longitude == -1.5)
        #expect(sample.altitude == 42.0)
        #expect(sample.speed == 28.5)
        #expect(sample.speedAccuracy == 1.0)
        #expect(sample.course == 270.0)
        #expect(sample.courseAccuracy == 3.0)
        #expect(sample.horizontalAccuracy == 5.0)
        #expect(sample.verticalAccuracy == 8.0)
    }
```
- [ ] **Step 7: Run test to verify it fails**
Run: `xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/LocationServiceTests/mapsCLLocationFieldsAndSessionTime`
Expected: FAIL — build error: cannot find `makeGPSSample` in scope.
- [ ] **Step 8: Write minimal implementation** (append the mapping to `lapCoachAi/Services/LocationService.swift`)
```swift
/// Pure, unit-testable mapping from a `CLLocation` onto a session-timed `GPSSample`.
/// `arrivalUptime` (= `ProcessInfo.processInfo.systemUptime`) and `wallNow`
/// (= `Date().timeIntervalSince1970`) are sampled by the delegate the instant the
/// fix arrives and injected here so the session-time math (spec §6.2) is
/// deterministic under test. Every field is copied verbatim — the blob keeps all
/// fixes with their accuracy so downstream can re-filter (spec §5.2).
func makeGPSSample(from location: CLLocation,
                   clock: ClockSync,
                   arrivalUptime: Double,
                   wallNow: Double) -> GPSSample {
    let fixAge = wallNow - location.timestamp.timeIntervalSince1970
    let t = clock.sessionTimeForGPS(arrivalUptime: arrivalUptime, fixAge: fixAge)
    return GPSSample(
        t: t,
        latitude: location.coordinate.latitude,
        longitude: location.coordinate.longitude,
        altitude: location.altitude,
        speed: location.speed,
        speedAccuracy: location.speedAccuracy,
        course: location.course,
        courseAccuracy: location.courseAccuracy,
        horizontalAccuracy: location.horizontalAccuracy,
        verticalAccuracy: location.verticalAccuracy
    )
}
```
- [ ] **Step 9: Run test to verify it passes**
Run: `xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/LocationServiceTests/mapsCLLocationFieldsAndSessionTime`
Expected: PASS
- [ ] **Step 10: Commit**
```bash
git add lapCoachAi/Services/LocationService.swift lapCoachAiTests/LocationServiceTests.swift && git commit -m "feat(recording): map CLLocation to session-timed GPSSample"
```

- [ ] **Step 11: Write the LocationService class** (hardware wiring — the live `CLLocationManager` is verified on-device, not in the simulator; append the seam protocol + class to `lapCoachAi/Services/LocationService.swift`)
```swift
/// The recording foundation's location-source seam (spec §2.1 assumption 3). A BLE
/// GPS could conform later with no schema change; only `LocationService` is built now.
protocol LocationSampleSource: AnyObject {
    var onSample: ((GPSSample) -> Void)? { get set }
    var onEvent: ((TelemetryEventKind) -> Void)? { get set }   // gpsGap / stationary (derived by the coordinator)
    var onError: ((String) -> Void)? { get set }
    func start(clock: ClockSync)
    func stop()
    func requestAuthorization()
    var authorizationStatus: CLAuthorizationStatus { get }
}

/// Sole owner of the app's `CLLocationManager`, configured per spec §7 for karting:
/// best-for-navigation accuracy, no distance filter, automotive activity type,
//// Iterates *every* fix in `didUpdateLocations` (background delivery batches them)
/// and emits each as a session-timed `GPSSample`. Not `@MainActor`: created on the
/// main thread (coordinator init), so the delegate callbacks arrive on the main run
/// loop; the coordinator's closures forward to the writer actor / hop as needed.
final class LocationService: NSObject, LocationSampleSource, CLLocationManagerDelegate {
    var onSample: ((GPSSample) -> Void)?
    var onEvent: ((TelemetryEventKind) -> Void)?
    var onError: ((String) -> Void)?

    private let manager = CLLocationManager()
    private var clock: ClockSync?

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBestForNavigation
        manager.distanceFilter = kCLDistanceFilterNone
        manager.activityType = .automotiveNavigation
        manager.pausesLocationUpdatesAutomatically = false
        manager.showsBackgroundLocationIndicator = true
    }

    var authorizationStatus: CLAuthorizationStatus {
        manager.authorizationStatus
    }

    func requestAuthorization() {
        // When-in-use is sufficient with the corrected `location` background mode (spec §7).
        if manager.authorizationStatus == .notDetermined {
            manager.requestWhenInUseAuthorization()
        }
    }

    func start(clock: ClockSync) {
        self.clock = clock
        // Enable background updates ONLY after asserting the plist declares the
        // "location" mode; otherwise iOS throws NSInvalidArgumentException (spec §7).
        if bundleHasLocationBackgroundMode(Bundle.main.infoDictionary ?? [:]) {
            manager.allowsBackgroundLocationUpdates = true
        } else {
            manager.allowsBackgroundLocationUpdates = false
            print("[LocationService] UIBackgroundModes missing 'location'; background GPS disabled.")
        }
        manager.startUpdatingLocation()
    }

    func stop() {
        manager.stopUpdatingLocation()
        clock = nil
    }

    // MARK: - CLLocationManagerDelegate

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let clock else { return }
        // One arrival instant for the whole batch; each fix's own timestamp gives its
        // age. Reading only `locations.last` (the shipped bug, spec §3.8) would drop
        // the other batched background fixes.
        let arrivalUptime = ProcessInfo.processInfo.systemUptime
        let wallNow = Date().timeIntervalSince1970
        for location in locations {
            let sample = makeGPSSample(from: location, clock: clock,
                                       arrivalUptime: arrivalUptime, wallNow: wallNow)
            onSample?(sample)
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        onError?("GPS error: \(error.localizedDescription)")
    }
}
```
- [ ] **Step 12: Build to verify it compiles**
Run: `xcodebuild build -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17'`
Expected: BUILD SUCCEEDED (nothing references `LocationService` yet — it is wired in Task 12; the two pure-function tests stay green).
- [ ] **Step 13: Commit**
```bash
git add lapCoachAi/Services/LocationService.swift && git commit -m "feat(recording): add LocationService, the sole CLLocationManager owner"
```

- [ ] **Step 14: Device verification** (the live `CLLocationManager` cannot be unit-tested; GPS is unreliable in the simulator)
Prerequisites (handled by the Info.plist/lifecycle task): `UIBackgroundModes = ["location"]` (lowercase) and when-in-use permission granted.
Temporary probe (remove after): `let svc = LocationService(); svc.onSample = { print("gps t=\($0.t) lat=\($0.latitude) spd=\($0.speed) hAcc=\($0.horizontalAccuracy)") }; svc.onError = { print("gps err \($0)") }; svc.requestAuthorization(); svc.start(clock: liveClock)`.
Checklist + expected observations:
1. Walk/drive outdoors. Expected: ~1 sample/sec, plausible lat/lon, `speed ≥ 0` when moving, `course ∈ 0..<360`, `hAcc` typically ≤ 10 m, `t` strictly increasing.
2. After `start`, the blue **background-location indicator bar** appears at the top of the screen.
3. Lock the screen (or background the app) mid-capture. Expected: samples keep printing (may arrive in bursts because background delivery batches — iterating all of `didUpdateLocations` captures them), `t` keeps increasing, no multi-second gap. Proves `allowsBackgroundLocationUpdates` + full-batch iteration.
4. No `NSInvalidArgumentException` crash at start. Then temporarily revert the plist to the legacy capitalized `"Location"`: confirm the log `UIBackgroundModes missing 'location'; background GPS disabled.` prints and the app does **not** crash (background updates simply stay off; the locked-screen check in (3) then fails until the plist task lands — expected).



### Task 10: MotionService (100 Hz CoreMotion DeviceMotion)

**Files:**
- Create: `lapCoachAi/Services/MotionService.swift`
- Test: `lapCoachAiTests/MotionServiceTests.swift`
- (Note: adding `NSMotionUsageDescription` to Info.plist is a separate permissions task; DeviceMotion attitude works without it, but it is required for App Store and for the motion-activity APIs later features want — see spec §10.)

**Interfaces:**
- Consumes:
  - `struct MotionSample` memberwise init `MotionSample(t:userAccel:rotationRate:attitude:)`, `struct QualityRecord` memberwise init `QualityRecord(t:vibrationRMS:clipCount:backgrounded:thermalState:)`, `typealias SessionTime = Double` (Task 3)
  - `struct ClockSync` — `func sessionTimeForMotion(motionTimestamp: Double) -> SessionTime` (Task 6)
- Produces:
  - `final class MotionService` — `var onBatch: (([MotionSample], QualityRecord) -> Void)?`, `var isAvailable: Bool { get }`, `func start(clock: ClockSync)`, `func stop()`
  - `func computeQuality(samples: [MotionSample], backgrounded: Bool, thermal: UInt8) -> QualityRecord`
  - `let motionClipThresholdG: Float`

- [ ] **Step 1: Write the failing test** (the pure quality math: DC-removed RMS orders by vibration amplitude; `clipCount` counts near-limit samples; metadata passthrough; empty-batch safety)
```swift
//
//  MotionServiceTests.swift
//  lapCoachAiTests
//

import Testing
import Foundation
@testable import lapCoachAi

@Suite struct MotionServiceTests {

    private func sample(t: SessionTime, accel: SIMD3<Float>) -> MotionSample {
        MotionSample(t: t,
                     userAccel: accel,
                     rotationRate: SIMD3<Float>(0, 0, 0),
                     attitude: SIMD4<Float>(1, 0, 0, 0))
    }

    @Test func steadySignalHasNearZeroVibration() {
        let samples = (0..<10).map { i in
            sample(t: SessionTime(i) * 0.01, accel: SIMD3<Float>(0.2, 0, 0))
        }
        let q = computeQuality(samples: samples, backgrounded: false, thermal: 0)
        #expect(q.vibrationRMS < 1e-4)
    }

    @Test func vibrationRMSGrowsWithAmplitude() {
        func alternating(_ a: Float, _ b: Float) -> [MotionSample] {
            (0..<10).map { i in
                sample(t: SessionTime(i) * 0.01,
                       accel: SIMD3<Float>(i % 2 == 0 ? a : b, 0, 0))
            }
        }
        // quiet alternates about mean 0.2 by ±0.1 → RMS 0.1; loud about 0.3 by ±0.2 → RMS 0.2.
        let quiet = computeQuality(samples: alternating(0.1, 0.3), backgrounded: false, thermal: 0)
        let loud  = computeQuality(samples: alternating(0.1, 0.5), backgrounded: false, thermal: 0)
        #expect(abs(quiet.vibrationRMS - 0.1) < 1e-4)
        #expect(abs(loud.vibrationRMS - 0.2) < 1e-4)
        #expect(loud.vibrationRMS > quiet.vibrationRMS)
    }

    @Test func clipCountCountsNearLimitSamples() {
        var samples: [MotionSample] = []
        samples.append(sample(t: 0.00, accel: SIMD3<Float>(8.0, 0, 0)))   // clipped (x ≥ 7.5)
        samples.append(sample(t: 0.01, accel: SIMD3<Float>(0.1, 0, 0)))   // fine
        samples.append(sample(t: 0.02, accel: SIMD3<Float>(0, -9.0, 0)))  // clipped (|y| ≥ 7.5)
        samples.append(sample(t: 0.03, accel: SIMD3<Float>(0, 0, 7.5)))   // clipped (z == 7.5)
        for i in 4..<10 {
            samples.append(sample(t: SessionTime(i) * 0.01, accel: SIMD3<Float>(0.1, 0.1, 0.1)))
        }
        let q = computeQuality(samples: samples, backgrounded: false, thermal: 0)
        #expect(q.clipCount == 3)
    }

    @Test func passesThroughMetadataAndFirstSampleTime() {
        let samples = [
            sample(t: 4.2, accel: SIMD3<Float>(0.1, 0, 0)),
            sample(t: 4.3, accel: SIMD3<Float>(0.1, 0, 0)),
        ]
        let q = computeQuality(samples: samples, backgrounded: true, thermal: 2)
        #expect(q.t == 4.2)
        #expect(q.backgrounded == true)
        #expect(q.thermalState == 2)
    }

    @Test func emptyBatchReturnsZeroedMetrics() {
        let q = computeQuality(samples: [], backgrounded: false, thermal: 1)
        #expect(q.vibrationRMS == 0)
        #expect(q.clipCount == 0)
        #expect(q.thermalState == 1)
    }
}
```
- [ ] **Step 2: Run test to verify it fails**
Run: `xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/MotionServiceTests`
Expected: FAIL — build error: cannot find `computeQuality` in scope (function not yet defined).
- [ ] **Step 3: Write minimal implementation** (create the file with the clip constant + pure quality math)
```swift
//
//  MotionService.swift
//  lapCoachAi
//
//  100 Hz CoreMotion DeviceMotion capture. See design spec §6.3.
//

import Foundation
import CoreMotion
import UIKit

/// Near-sensor-limit threshold in g. iPhone accelerometers saturate around ±8 g; a
/// `userAcceleration` axis at/above this is counted as clipped so downstream can
/// distrust that window (spec §6.3 quality metrics).
let motionClipThresholdG: Float = 7.5

/// Pure, unit-testable quality math for one motion batch. `vibrationRMS` is the RMS
/// of the DC-removed `userAccel` magnitude — an AC/vibration-energy proxy for mount
/// quality (spec §5.2 quality record): a steady signal yields ~0, a vibrating one
/// grows with amplitude. `clipCount` is the number of samples with any axis at/above
/// the sensor limit. `t` is the batch's first sample time (the record's `firstT`).
func computeQuality(samples: [MotionSample], backgrounded: Bool, thermal: UInt8) -> QualityRecord {
    guard !samples.isEmpty else {
        return QualityRecord(t: 0, vibrationRMS: 0, clipCount: 0,
                             backgrounded: backgrounded, thermalState: thermal)
    }

    let magnitudes: [Float] = samples.map { sample in
        let v = sample.userAccel
        return (v.x * v.x + v.y * v.y + v.z * v.z).squareRoot()
    }
    let mean = magnitudes.reduce(0, +) / Float(magnitudes.count)
    let sumSquares = magnitudes.reduce(Float(0)) { acc, m in
        let d = m - mean
        return acc + d * d
    }
    let vibrationRMS = (sumSquares / Float(magnitudes.count)).squareRoot()

    var clips = 0
    for sample in samples {
        let v = sample.userAccel
        if abs(v.x) >= motionClipThresholdG
            || abs(v.y) >= motionClipThresholdG
            || abs(v.z) >= motionClipThresholdG {
            clips += 1
        }
    }

    return QualityRecord(
        t: samples[0].t,
        vibrationRMS: vibrationRMS,
        clipCount: UInt16(clamping: clips),
        backgrounded: backgrounded,
        thermalState: thermal
    )
}
```
- [ ] **Step 4: Run test to verify it passes**
Run: `xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/MotionServiceTests`
Expected: PASS (all five quality tests green)
- [ ] **Step 5: Commit**
```bash
git add lapCoachAi/Services/MotionService.swift lapCoachAiTests/MotionServiceTests.swift && git commit -m "feat(recording): add motion batch quality metrics"
```

- [ ] **Step 6: Write the MotionService class** (hardware wiring — the live `CMMotionManager` is verified on-device; the simulator has no DeviceMotion so `isAvailable` is false there. Append to `lapCoachAi/Services/MotionService.swift`)
```swift
/// Runs `CMMotionManager` DeviceMotion at 100 Hz on a dedicated serial queue (never
/// main), buffering samples and emitting ~1 Hz batches each with one quality record.
/// Stores raw device-frame values under reference frame `.xArbitraryZVertical` (no
/// magnetometer); orientation is resolved offline (spec §6.3). No 2nd IMU is in
/// scope, so this is a concrete class, not a protocol. `onBatch` fires on the motion
/// queue — the coordinator forwards to the writer actor and hops to main for the UI.
final class MotionService {
    var onBatch: (([MotionSample], QualityRecord) -> Void)?

    private let motionManager = CMMotionManager()
    private let queue: OperationQueue
    private var clock: ClockSync?
    private var buffer: [MotionSample] = []
    private var lastFlushT: SessionTime = 0
    private let flushInterval: SessionTime = 1.0

    private let backgroundLock = NSLock()
    private var backgroundedFlag = false
    private var lifecycleObservers: [NSObjectProtocol] = []

    init() {
        queue = OperationQueue()
        queue.name = "MesanTechnologies.lapCoachAi.motion"
        queue.maxConcurrentOperationCount = 1   // serial; never main
        queue.qualityOfService = .userInitiated
        motionManager.deviceMotionUpdateInterval = 0.01   // 100 Hz

        let center = NotificationCenter.default
        lifecycleObservers.append(center.addObserver(
            forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.setBackgrounded(true) })
        lifecycleObservers.append(center.addObserver(
            forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.setBackgrounded(false) })
    }

    deinit {
        let center = NotificationCenter.default
        for observer in lifecycleObservers { center.removeObserver(observer) }
    }

    var isAvailable: Bool { motionManager.isDeviceMotionAvailable }

    func start(clock: ClockSync) {
        guard motionManager.isDeviceMotionAvailable else {
            print("[MotionService] DeviceMotion unavailable; recording GPS-only.")
            return
        }
        self.clock = clock
        buffer.removeAll(keepingCapacity: true)
        lastFlushT = 0
        motionManager.startDeviceMotionUpdates(using: .xArbitraryZVertical, to: queue) { [weak self] motion, error in
            guard let self else { return }
            if let error {
                print("[MotionService] Motion error: \(error.localizedDescription)")
                return
            }
            guard let motion, let clock = self.clock else { return }
            // CMDeviceMotion.timestamp is uptime-domain (spec §6.2).
            let t = clock.sessionTimeForMotion(motionTimestamp: motion.timestamp)
            let sample = MotionSample(
                t: t,
                userAccel: SIMD3<Float>(Float(motion.userAcceleration.x),
                                        Float(motion.userAcceleration.y),
                                        Float(motion.userAcceleration.z)),
                rotationRate: SIMD3<Float>(Float(motion.rotationRate.x),
                                           Float(motion.rotationRate.y),
                                           Float(motion.rotationRate.z)),
                attitude: SIMD4<Float>(Float(motion.attitude.quaternion.w),
                                       Float(motion.attitude.quaternion.x),
                                       Float(motion.attitude.quaternion.y),
                                       Float(motion.attitude.quaternion.z))
            )
            self.buffer.append(sample)
            if t - self.lastFlushT >= self.flushInterval {
                self.flush(currentT: t)
            }
        }
    }

    func stop() {
        motionManager.stopDeviceMotionUpdates()
        // Flush the tail on the same serial queue so it can't race an in-flight update.
        queue.addOperation { [weak self] in
            guard let self else { return }
            self.flush(currentT: self.buffer.last?.t ?? self.lastFlushT)
            self.clock = nil
        }
    }

    private func flush(currentT: SessionTime) {
        guard !buffer.isEmpty else { return }
        let batch = buffer
        buffer.removeAll(keepingCapacity: true)
        lastFlushT = currentT
        let quality = computeQuality(
            samples: batch,
            backgrounded: currentBackgrounded(),
            thermal: UInt8(clamping: ProcessInfo.processInfo.thermalState.rawValue)
        )
        onBatch?(batch, quality)
    }

    private func setBackgrounded(_ value: Bool) {
        backgroundLock.lock()
        backgroundedFlag = value
        backgroundLock.unlock()
    }

    private func currentBackgrounded() -> Bool {
        backgroundLock.lock()
        defer { backgroundLock.unlock() }
        return backgroundedFlag
    }
}
```
- [ ] **Step 7: Build to verify it compiles**
Run: `xcodebuild build -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17'`
Expected: BUILD SUCCEEDED (nothing references `MotionService` yet — it is wired in Task 12; the five quality tests stay green).
- [ ] **Step 8: Commit**
```bash
git add lapCoachAi/Services/MotionService.swift && git commit -m "feat(recording): add MotionService 100Hz DeviceMotion capture"
```

- [ ] **Step 9: Device verification** (the live 100 Hz `CMMotionManager` cannot be unit-tested; the simulator reports `isDeviceMotionAvailable == false`)
Prerequisite (handled by the permissions task): `NSMotionUsageDescription` present in Info.plist (spec §10).
Temporary probe (remove after): `let m = MotionService(); m.onBatch = { batch, q in print("motion n=\(batch.count) t0=\(batch.first?.t ?? -1) rms=\(q.vibrationRMS) clips=\(q.clipCount) bg=\(q.backgrounded) thermal=\(q.thermalState)") }; m.start(clock: liveClock)`.
Checklist + expected observations:
1. Phone still on a table. Expected: `onBatch` fires ~once per second with ~100 samples per batch (100 Hz), `t0` increasing by ~1.0 each batch, `vibrationRMS` near 0, `clips == 0`.
2. Shake / tap the phone. Expected: `vibrationRMS` rises visibly; a hard tap may register `clips > 0`.
3. Mount on a kart/car and drive a stint. Expected: sustained ~100 samples/s, `vibrationRMS` elevated (mount/engine vibration), `thermalState` climbs over a long stint (0→1→2).
4. Background the app mid-capture (while `LocationService` is running to keep the app alive via the `location` background mode). Expected: batches keep arriving with `bg == true`.
5. UI stays responsive throughout — the dedicated serial queue never blocks main.


### Task 11: SessionStore (@ModelActor SwiftData row writer)

**Files:**
- Create: `lapCoachAi/Telemetry/SessionStore.swift`
- Test: `lapCoachAiTests/SessionStoreTests.swift`

**Interfaces:**
- Consumes (from Task 3): `typealias SessionTime = Double`.
- Consumes (from Task 2 — must land first): `LapSession` (@Model) with added `trackId: UUID?`, `telemetryFileName: String?`, `anchorWallEpoch: Double?`, `anchorUptime: Double?`, `state: String = "complete"`, `schemaVersion: Int = 2`, `worstThermalState: Int?`, plus existing `init(id:trackName:date:totalLaps:bestLapTime:userId:)`, `bestLapTime: Double`, `totalLaps: Int`, `@Relationship … lapData: [LapData]`; and `LapData` (@Model) with added `startT: Double?`, `endT: Double?`, `isComplete: Bool = true`, `isOutLap: Bool = false`, plus existing `init(lapNumber:lapTime:maxSpeed:avgSpeed:)` and `session: LapSession?`.
- Produces (verbatim frozen contract, consumed by Task 12 `RecordingCoordinator(sessionStore:)` and the Task-13 recovery service):
```swift
struct RecoverableSession: Sendable { var id: UUID; var fileName: String; var trackId: UUID? }
@ModelActor actor SessionStore {
    func beginSession(id: UUID, trackId: UUID?, trackName: String, userId: String?, fileName: String,
                      anchorWallEpoch: Double, anchorUptime: Double, date: Date) throws
    func appendLap(sessionId: UUID, lapNumber: Int, lapTime: TimeInterval, startT: SessionTime, endT: SessionTime,
                   isComplete: Bool, isOutLap: Bool, maxSpeed: Double, avgSpeed: Double) throws
    func finalizeSession(sessionId: UUID, totalLaps: Int, bestLapTime: TimeInterval, worstThermalState: Int) throws
    func markRecovered(sessionId: UUID) throws
    func recoverableSessions() throws -> [RecoverableSession]
    func deleteOrphanTelemetry(olderThan seconds: TimeInterval, knownFileNames: Set<String>) throws
}
```
Also produces two internal helpers used by tests/recovery (additive, not part of the frozen public surface): `func snapshot(sessionId:) throws -> SessionSnapshot?` and a directory-injectable `func deleteOrphanTelemetry(in:olderThan:knownFileNames:) throws`.

- [ ] **Step 1: Write the failing tests**
```swift
// SessionStoreTests.swift
// LapCoachAI — in-memory @ModelActor tests for the recording row writer.

import Testing
import Foundation
import SwiftData
@testable import lapCoachAi

@Suite("SessionStore")
struct SessionStoreTests {

    /// A fresh in-memory store per test. The returned actor retains its ModelContainer,
    /// so nothing else needs to hold it alive.
    private func makeStore() throws -> SessionStore {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: LapSession.self, LapData.self, configurations: config)
        return SessionStore(modelContainer: container)
    }

    @Test("begin → out-lap + 2 laps → finalize; the out-lap never becomes best")
    func lifecycleExcludesOutLapFromBest() async throws {
        let store = try makeStore()
        let sessionId = UUID()
        let trackId = UUID()

        try await store.beginSession(
            id: sessionId, trackId: trackId, trackName: "ProKart Karachi",
            userId: "user-1", fileName: "\(sessionId).lct",
            anchorWallEpoch: 1_700_000_000, anchorUptime: 12_345, date: Date()
        )

        // Out-lap is deliberately the FASTEST time — it must still be excluded from best.
        try await store.appendLap(sessionId: sessionId, lapNumber: 0, lapTime: 30.0,
                                  startT: 0, endT: 30, isComplete: true, isOutLap: true,
                                  maxSpeed: 34, avgSpeed: 20)
        try await store.appendLap(sessionId: sessionId, lapNumber: 1, lapTime: 45.0,
                                  startT: 30, endT: 75, isComplete: true, isOutLap: false,
                                  maxSpeed: 33, avgSpeed: 26)
        try await store.appendLap(sessionId: sessionId, lapNumber: 2, lapTime: 43.5,
                                  startT: 75, endT: 118.5, isComplete: true, isOutLap: false,
                                  maxSpeed: 35, avgSpeed: 27)

        let mid = try #require(try await store.snapshot(sessionId: sessionId))
        #expect(mid.lapCount == 3)
        #expect(mid.outLapCount == 1)
        #expect(mid.completeLapCount == 2)
        #expect(mid.state == "recording")
        #expect(mid.totalLaps == 0)          // not stamped until finalize
        #expect(mid.bestLapTime == 43.5)     // incremental best already excludes the 30.0 out-lap
        #expect(mid.bestLapTime != 30.0)

        try await store.finalizeSession(sessionId: sessionId, totalLaps: 2,
                                        bestLapTime: 43.5, worstThermalState: 2)

        let done = try #require(try await store.snapshot(sessionId: sessionId))
        #expect(done.state == "complete")
        #expect(done.totalLaps == 2)
        #expect(done.bestLapTime == 43.5)
        #expect(done.worstThermalState == 2)
        #expect(done.lapCount == 3)
    }

    @Test("a stop-mid-lap partial (isComplete == false) never sets bestLapTime")
    func partialLapNeverSetsBest() async throws {
        let store = try makeStore()
        let sessionId = UUID()
        try await store.beginSession(
            id: sessionId, trackId: nil, trackName: "Test Track", userId: nil,
            fileName: "\(sessionId).lct",
            anchorWallEpoch: 1_700_000_000, anchorUptime: 10, date: Date()
        )
        try await store.appendLap(sessionId: sessionId, lapNumber: 1, lapTime: 50.0,
                                  startT: 0, endT: 50, isComplete: true, isOutLap: false,
                                  maxSpeed: 30, avgSpeed: 25)
        // Faster, but incomplete — must be ignored for best.
        try await store.appendLap(sessionId: sessionId, lapNumber: 2, lapTime: 40.0,
                                  startT: 50, endT: 90, isComplete: false, isOutLap: false,
                                  maxSpeed: 31, avgSpeed: 26)

        let snap = try #require(try await store.snapshot(sessionId: sessionId))
        #expect(snap.lapCount == 2)
        #expect(snap.completeLapCount == 1)
        #expect(snap.bestLapTime == 50.0)
    }

    @Test("recoverableSessions returns only un-finalized recording sessions")
    func recoverableSessionsFindsUnfinalized() async throws {
        let store = try makeStore()
        let recordingId = UUID()
        let recordingTrack = UUID()
        let completedId = UUID()

        try await store.beginSession(
            id: recordingId, trackId: recordingTrack, trackName: "Live",
            userId: "u", fileName: "\(recordingId).lct",
            anchorWallEpoch: 1, anchorUptime: 2, date: Date()
        )
        try await store.beginSession(
            id: completedId, trackId: nil, trackName: "Done",
            userId: "u", fileName: "\(completedId).lct",
            anchorWallEpoch: 3, anchorUptime: 4, date: Date()
        )
        try await store.finalizeSession(sessionId: completedId, totalLaps: 1,
                                        bestLapTime: 60, worstThermalState: 0)

        let recoverables = try await store.recoverableSessions()
        #expect(recoverables.count == 1)
        let found = try #require(recoverables.first)
        #expect(found.id == recordingId)
        #expect(found.fileName == "\(recordingId).lct")
        #expect(found.trackId == recordingTrack)
    }

    @Test("deleteOrphanTelemetry removes only old, unknown .lct files")
    func deleteOrphanTelemetryRemovesOldUnknownFiles() async throws {
        let store = try makeStore()
        let fm = FileManager.default
        let dir = fm.temporaryDirectory
            .appendingPathComponent("lct-orphan-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }

        func write(_ name: String, ageSeconds: TimeInterval) throws -> URL {
            let url = dir.appendingPathComponent(name)
            try Data("x".utf8).write(to: url)
            try fm.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -ageSeconds)],
                                 ofItemAtPath: url.path)
            return url
        }

        let oldUnknown = try write("old-unknown.lct", ageSeconds: 1_000)
        let oldKnown = try write("old-known.lct", ageSeconds: 1_000)
        let freshUnknown = try write("fresh-unknown.lct", ageSeconds: 0)
        let oldNonLct = try write("notes.txt", ageSeconds: 1_000)

        try await store.deleteOrphanTelemetry(in: dir, olderThan: 100,
                                              knownFileNames: ["old-known.lct"])

        #expect(!fm.fileExists(atPath: oldUnknown.path))  // old + unknown → deleted
        #expect(fm.fileExists(atPath: oldKnown.path))     // known name → kept
        #expect(fm.fileExists(atPath: freshUnknown.path)) // too new → kept
        #expect(fm.fileExists(atPath: oldNonLct.path))    // not .lct → kept
    }
}
```
- [ ] **Step 2: Run tests to verify they fail**
Run: `xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/SessionStoreTests`
Expected: FAIL — does not compile: `SessionStore`, `RecoverableSession`, and `SessionSnapshot` are not defined.
- [ ] **Step 3: Write minimal implementation**
```swift
// SessionStore.swift
// LapCoachAI — The sole writer of SwiftData rows during a recording session.
// Runs on its own ModelContext (via @ModelActor) so the recording hot path never
// contends with the UI's mainContext. Writes one LapData row per lap crossing; the
// binary .lct blob is owned separately by TelemetryWriter.

import Foundation
import SwiftData

/// A Sendable snapshot of an un-finalized session, used by crash recovery.
struct RecoverableSession: Sendable, Equatable {
    var id: UUID
    var fileName: String
    var trackId: UUID?
}

/// A Sendable read snapshot of a session's persisted state (recovery/tests).
/// @Model objects are not Sendable, so callers off the actor read this value copy.
struct SessionSnapshot: Sendable, Equatable {
    var id: UUID
    var state: String
    var totalLaps: Int
    var bestLapTime: Double
    var worstThermalState: Int?
    var lapCount: Int
    var outLapCount: Int
    var completeLapCount: Int
}

enum SessionStoreError: Error, Equatable {
    case sessionNotFound(UUID)
}

@ModelActor
actor SessionStore {

    // MARK: - Session lifecycle

    /// Insert the session row in `state == "recording"` with clock anchors and the blob file name.
    func beginSession(id: UUID, trackId: UUID?, trackName: String, userId: String?, fileName: String,
                      anchorWallEpoch: Double, anchorUptime: Double, date: Date) throws {
        let session = LapSession(id: id, trackName: trackName, date: date,
                                 totalLaps: 0, bestLapTime: 0, userId: userId)
        session.trackId = trackId
        session.telemetryFileName = fileName
        session.anchorWallEpoch = anchorWallEpoch
        session.anchorUptime = anchorUptime
        session.state = "recording"
        session.schemaVersion = 2
        modelContext.insert(session)
        try modelContext.save()
    }

    /// Insert one lap row per crossing. `bestLapTime` is only ever lowered by a
    /// completed, non-out-lap; partials and the out-lap can never set it.
    func appendLap(sessionId: UUID, lapNumber: Int, lapTime: TimeInterval,
                   startT: SessionTime, endT: SessionTime,
                   isComplete: Bool, isOutLap: Bool,
                   maxSpeed: Double, avgSpeed: Double) throws {
        guard let session = try fetchSession(id: sessionId) else {
            throw SessionStoreError.sessionNotFound(sessionId)
        }
        let lap = LapData(lapNumber: lapNumber, lapTime: lapTime,
                          maxSpeed: maxSpeed, avgSpeed: avgSpeed)
        lap.startT = startT
        lap.endT = endT
        lap.isComplete = isComplete
        lap.isOutLap = isOutLap
        modelContext.insert(lap)
        lap.session = session   // sets the inverse; row joins the cascade relationship
        if isComplete && !isOutLap && (session.bestLapTime == 0 || lapTime < session.bestLapTime) {
            session.bestLapTime = lapTime
        }
        try modelContext.save()
    }

    /// Stamp the aggregate stats and flip the session to `"complete"`.
    func finalizeSession(sessionId: UUID, totalLaps: Int, bestLapTime: TimeInterval,
                         worstThermalState: Int) throws {
        guard let session = try fetchSession(id: sessionId) else {
            throw SessionStoreError.sessionNotFound(sessionId)
        }
        session.totalLaps = totalLaps
        session.bestLapTime = bestLapTime
        session.worstThermalState = worstThermalState
        session.state = "complete"
        try modelContext.save()
    }

    /// Mark a crash-recovered session so it is not re-processed on the next launch.
    func markRecovered(sessionId: UUID) throws {
        guard let session = try fetchSession(id: sessionId) else {
            throw SessionStoreError.sessionNotFound(sessionId)
        }
        session.state = "recovered"
        try modelContext.save()
    }

    // MARK: - Recovery queries

    /// All sessions still `state == "recording"` — the crash-recovery candidates.
    func recoverableSessions() throws -> [RecoverableSession] {
        let descriptor = FetchDescriptor<LapSession>(
            predicate: #Predicate { $0.state == "recording" }
        )
        let sessions = try modelContext.fetch(descriptor)
        return sessions.compactMap { session in
            guard let fileName = session.telemetryFileName else { return nil }
            return RecoverableSession(id: session.id, fileName: fileName, trackId: session.trackId)
        }
    }

    /// A value snapshot taken on the actor's own context (safe to hand off-actor).
    func snapshot(sessionId: UUID) throws -> SessionSnapshot? {
        guard let s = try fetchSession(id: sessionId) else { return nil }
        let laps = s.lapData
        return SessionSnapshot(
            id: s.id,
            state: s.state,
            totalLaps: s.totalLaps,
            bestLapTime: s.bestLapTime,
            worstThermalState: s.worstThermalState,
            lapCount: laps.count,
            outLapCount: laps.filter { $0.isOutLap }.count,
            completeLapCount: laps.filter { $0.isComplete && !$0.isOutLap }.count
        )
    }

    // MARK: - Orphan telemetry cleanup

    /// Delete `.lct` files older than the cutoff whose names are not backed by a known session.
    func deleteOrphanTelemetry(olderThan seconds: TimeInterval, knownFileNames: Set<String>) throws {
        try deleteOrphanTelemetry(in: Self.telemetryDirectory(),
                                  olderThan: seconds, knownFileNames: knownFileNames)
    }

    /// Directory-injectable core so cleanup is unit-testable against a temp folder.
    func deleteOrphanTelemetry(in directory: URL, olderThan seconds: TimeInterval,
                               knownFileNames: Set<String>) throws {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return }
        // Protect EVERY file still referenced by a persisted session row, not only the
        // caller-supplied names. Otherwise completed sessions' .lct blobs (which are never
        // in knownFileNames) would be deleted after `seconds`, destroying analysis data
        // the downstream sub-projects depend on (spec §15).
        var keep = knownFileNames
        keep.formUnion(try modelContext.fetch(FetchDescriptor<LapSession>())
            .compactMap { $0.telemetryFileName })
        let cutoff = Date().addingTimeInterval(-seconds)
        for url in entries where url.pathExtension == "lct" {
            if keep.contains(url.lastPathComponent) { continue }
            guard let modified = try? url.resourceValues(forKeys: [.contentModificationDateKey])
                .contentModificationDate else { continue }
            if modified < cutoff {
                try fm.removeItem(at: url)
            }
        }
    }

    /// `Application Support/Telemetry` — where TelemetryWriter stores `<sessionUUID>.lct`.
    static func telemetryDirectory() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Telemetry", isDirectory: true)
    }

    // MARK: - Helpers

    private func fetchSession(id: UUID) throws -> LapSession? {
        var descriptor = FetchDescriptor<LapSession>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return try modelContext.fetch(descriptor).first
    }
}
```
- [ ] **Step 4: Run tests to verify they pass**
Run: `xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/SessionStoreTests`
Expected: PASS — all four tests green (out-lap and partial excluded from best; recoverable finds the un-finalized session; orphan cleanup deletes only the old unknown `.lct`).
- [ ] **Step 5: Commit**
```bash
git add lapCoachAi/Telemetry/SessionStore.swift lapCoachAiTests/SessionStoreTests.swift && git commit -m "feat(recording): SessionStore @ModelActor row writer with out-lap-safe best time"
```


### Task 12: RecordingCoordinator (recording lifecycle owner / wiring)

**Files:**
- Create: `lapCoachAi/Recording/RecordingCoordinator.swift` — the `RecordingCoordinatorDelegate` protocol and `RecordingCoordinator` `@MainActor final class`.
- Test: `lapCoachAiTests/RecordingCoordinatorTests.swift`

**Interfaces:**
- Consumes (verbatim from Frozen Interfaces / earlier tasks): `LocationSampleSource` (`onSample`/`onEvent`/`onError`, `start(clock:)`, `stop()`, `requestAuthorization()`); `MotionService` (`onBatch`, `start(clock:)`, `stop()`); `SessionStore.beginSession(id:trackId:trackName:userId:fileName:anchorWallEpoch:anchorUptime:date:)`, `.appendLap(sessionId:lapNumber:lapTime:startT:endT:isComplete:isOutLap:maxSpeed:avgSpeed:)`, `.finalizeSession(sessionId:totalLaps:bestLapTime:worstThermalState:)`; `TrackStore.startFinishGate(for:)`, `.calibrateStartFinish(trackId:crossingLat:crossingLon:courseDegrees:width:)`; `TelemetryWriter.init(fileURL:header:)`, `.appendGPS`, `.appendMotionBatch(_:quality:)`, `.appendEvent`, `.appendReanchor`, `.flush()`, `.finalize()`, `.abort()`; `ClockSync.start(now:)`, `.reanchor(now:)`, `.anchorUptime`, `.anchorWallEpoch`; `LapTimingEngine.init(gate:)`, `.ingest(_:)`; `GPSSample`, `MotionSample`, `QualityRecord`, `TelemetryEvent`, `TelemetryEventKind`, `ReanchorRecord`, `TelemetryHeader`, `GateLine`, `LapCrossing`, `TrackModel`, `typealias SessionTime = Double`.
- Produces (consumed by the later `SessionViewModel` UI-adapter task): `@MainActor protocol RecordingCoordinatorDelegate` and `@MainActor final class RecordingCoordinator { enum Phase { case idle, armed, lapping, stopping }; weak var delegate; private(set) var phase; private(set) var telemetryFileURL: URL?; init(location:motion:sessionStore:trackStore:now:); func requestLocationPermission(); func start(track:userId:); func stop() async; func cancel() async }`.

Note: the frozen `SessionStore` exposes **no** row-delete, so `cancel()` discards the blob (abort writer + delete `.lct`) and leaves the `state == "recording"` row for `SessionRecoveryService`/orphan cleanup (spec §8) — the only behavior consistent with the frozen surface.

---

- [ ] **Step 1: Write the failing tests**

Create `lapCoachAiTests/RecordingCoordinatorTests.swift`:

```swift
//  RecordingCoordinatorTests.swift
//  lapCoachAiTests

import Testing
import Foundation
import CoreLocation
import SwiftData
@testable import lapCoachAi

// MARK: - Test doubles

/// Fake source the test feeds synthetic GPS samples into.
final class FakeLocationSource: LocationSampleSource {
    var onSample: ((GPSSample) -> Void)?
    var onEvent: ((TelemetryEventKind) -> Void)?
    var onError: ((String) -> Void)?
    private(set) var didStart = false
    private(set) var didStop = false
    var authorizationStatus: CLAuthorizationStatus = .authorizedWhenInUse

    func start(clock: ClockSync) { didStart = true }
    func stop() { didStop = true }
    func requestAuthorization() {}

    func emit(_ sample: GPSSample) { onSample?(sample) }
}

@MainActor
final class SpyDelegate: RecordingCoordinatorDelegate {
    var completedLapNumbers: [Int] = []
    var stateChanges: [Bool] = []
    var errors: [String] = []
    var liveUpdateCount = 0

    func recordingLiveDidUpdate(lapTime: TimeInterval, speed: Double, location: CLLocation?, coordinates: [CLLocationCoordinate2D]) {
        liveUpdateCount += 1
    }
    func recordingDidCompleteLap(number: Int, lapTime: TimeInterval, best: TimeInterval, last: TimeInterval, total: Int) {
        completedLapNumbers.append(number)
    }
    func recordingStateDidChange(isRecording: Bool) { stateChanges.append(isRecording) }
    func recordingDidError(_ message: String) { errors.append(message) }
}

// MARK: - Synthetic circuit

/// Rectangular circuit whose start/finish line is an east-west segment centred at (lat0, lon0).
/// Each loop crosses the line once heading due north, then returns south well east of the gate so
/// the return leg never intersects the finite gate segment.
private enum SyntheticTrack {
    static let lat0 = 37.0
    static let lon0 = -122.0
    static let metersPerDegLat = 111_320.0
    static var metersPerDegLon: Double { 111_320.0 * cos(lat0 * .pi / 180) }

    static func coord(n: Double, e: Double) -> (lat: Double, lon: Double) {
        (lat0 + n / metersPerDegLat, lon0 + e / metersPerDegLon)
    }
    static func bearing(dn: Double, de: Double) -> Double {
        var deg = atan2(de, dn) * 180 / .pi
        if deg < 0 { deg += 360 }
        return deg
    }
    static func leg(from a: (n: Double, e: Double), to b: (n: Double, e: Double),
                    speed: Double, t: inout Double, into arr: inout [GPSSample]) {
        let dn = b.n - a.n, de = b.e - a.e
        let dist = (dn * dn + de * de).squareRoot()
        let steps = max(1, Int(dist / speed))
        let course = bearing(dn: dn, de: de)
        for i in 0...steps {
            let f = Double(i) / Double(steps)
            let c = coord(n: a.n + dn * f, e: a.e + de * f)
            arr.append(GPSSample(t: t, latitude: c.lat, longitude: c.lon, altitude: 10,
                                 speed: speed, speedAccuracy: 1, course: course, courseAccuracy: 5,
                                 horizontalAccuracy: 5, verticalAccuracy: 5))
            t += 1
        }
    }
    static func stream(loops: Int, speed: Double = 20) -> [GPSSample] {
        var arr: [GPSSample] = []
        var t: Double = 0
        let south = (n: -300.0, e: 0.0)        // >15 s / 300 m before the line: clears the debounce
        let north = (n: 130.0, e: 0.0)
        let northEast = (n: 130.0, e: 300.0)
        let southEast = (n: -300.0, e: 300.0)
        for _ in 0..<loops {
            leg(from: south, to: north, speed: speed, t: &t, into: &arr)         // crosses line, course 0
            leg(from: north, to: northEast, speed: speed, t: &t, into: &arr)     // east, north of line
            leg(from: northEast, to: southEast, speed: speed, t: &t, into: &arr) // south, far east of gate
            leg(from: southEast, to: south, speed: speed, t: &t, into: &arr)     // west, south of line
        }
        return arr
    }
}

// MARK: - Environment

@MainActor
private struct TestEnv {
    let container: ModelContainer
    let coordinator: RecordingCoordinator
    let fakeLocation: FakeLocationSource
    let spy: SpyDelegate
    let track: TrackModel

    init() throws {
        let schema = Schema([LapSession.self, LapData.self, TrackModel.self, TrackGate.self])
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        container = try ModelContainer(for: schema, configurations: config)

        let store = SessionStore(modelContainer: container)
        let trackStore = TrackStore(context: ModelContext(container))
        trackStore.seedSampleTracksIfNeeded()
        track = trackStore.allTracks().first!
        trackStore.calibrateStartFinish(trackId: track.id,
                                        crossingLat: SyntheticTrack.lat0,
                                        crossingLon: SyntheticTrack.lon0,
                                        courseDegrees: 0, width: 20)

        fakeLocation = FakeLocationSource()
        spy = SpyDelegate()
        coordinator = RecordingCoordinator(location: fakeLocation, motion: MotionService(),
                                           sessionStore: store, trackStore: trackStore,
                                           now: { (wall: 1_700_000_000, uptime: 1_000) })
        coordinator.delegate = spy
    }

    func laps() throws -> [LapData] {
        let ctx = ModelContext(container)
        return try ctx.fetch(FetchDescriptor<LapData>(sortBy: [SortDescriptor(\.lapNumber)]))
    }
    func session() throws -> LapSession? {
        let ctx = ModelContext(container)
        return try ctx.fetch(FetchDescriptor<LapSession>()).first
    }
}

// MARK: - Tests

@MainActor
struct RecordingCoordinatorTests {

    @Test func detectsOutLapAndLapsFiringDelegate() async throws {
        let env = try TestEnv()
        env.coordinator.start(track: env.track, userId: "u1")
        #expect(env.coordinator.phase == .armed)
        #expect(env.fakeLocation.didStart)
        #expect(env.spy.stateChanges == [true])

        let url = env.coordinator.telemetryFileURL
        for s in SyntheticTrack.stream(loops: 4) { env.fakeLocation.emit(s) }

        // 4 northbound crossings => out-lap boundary + laps 1, 2, 3.
        #expect(env.spy.completedLapNumbers == [1, 2, 3])
        #expect(env.coordinator.phase == .lapping)
        #expect(env.spy.liveUpdateCount > 0)

        await env.coordinator.stop()
        #expect(env.fakeLocation.didStop)
        #expect(env.spy.stateChanges == [true, false])

        let laps = try env.laps()
        #expect(laps.contains { $0.isOutLap && $0.lapNumber == 0 })
        let completed = laps.filter { $0.isComplete && !$0.isOutLap }
        #expect(completed.count == 3)
        #expect(completed.allSatisfy { $0.lapTime > 0 })

        if let url { try? FileManager.default.removeItem(at: url) }
    }

    @Test func stopFinalizesPartialLapAndSession() async throws {
        let env = try TestEnv()
        env.coordinator.start(track: env.track, userId: "u1")
        let url = env.coordinator.telemetryFileURL
        for s in SyntheticTrack.stream(loops: 4) { env.fakeLocation.emit(s) }
        await env.coordinator.stop()

        let laps = try env.laps()
        // In-progress 4th lap stored as an incomplete partial that can never become "best".
        #expect(laps.contains { !$0.isComplete && $0.lapNumber == 4 })

        let session = try #require(try env.session())
        #expect(session.state == "complete")
        #expect(session.totalLaps == 3)
        #expect(session.bestLapTime > 0)

        if let url { try? FileManager.default.removeItem(at: url) }
    }

    @Test func cancelAbortsAndDeletesFile() async throws {
        let env = try TestEnv()
        env.coordinator.start(track: env.track, userId: "u1")
        let url = try #require(env.coordinator.telemetryFileURL)
        #expect(FileManager.default.fileExists(atPath: url.path))

        for s in SyntheticTrack.stream(loops: 1) { env.fakeLocation.emit(s) }
        await env.coordinator.cancel()

        #expect(env.coordinator.phase == .idle)
        #expect(!FileManager.default.fileExists(atPath: url.path))
        #expect(try env.laps().filter { $0.isComplete && !$0.isOutLap }.isEmpty)
        #expect((try env.session())?.state == "recording")
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/RecordingCoordinatorTests/detectsOutLapAndLapsFiringDelegate`
Expected: FAIL — build error: `cannot find 'RecordingCoordinator' in scope` and `cannot find type 'RecordingCoordinatorDelegate'` (type not defined yet).

- [ ] **Step 3: Write minimal implementation**

Create `lapCoachAi/Recording/RecordingCoordinator.swift`. This version detects crossings, writes GPS/lap/event/motion records, and writes one lap row per crossing; `stop()`/`cancel()` here only drain and stop (partial-lap finalization, writer/session finalize, and file deletion are added in Step 7):

```swift
//  RecordingCoordinator.swift
//  lapCoachAi
//
//  Recording lifecycle owner: owns the ClockSync anchor, the .lct TelemetryWriter, and the
//  LapTimingEngine, and routes LocationService / MotionService callbacks into the writer, the
//  timing engine, the SessionStore, and the presentation delegate.

import Foundation
import CoreLocation
import SwiftData

@MainActor
protocol RecordingCoordinatorDelegate: AnyObject {
    func recordingLiveDidUpdate(lapTime: TimeInterval, speed: Double, location: CLLocation?, coordinates: [CLLocationCoordinate2D])
    func recordingDidCompleteLap(number: Int, lapTime: TimeInterval, best: TimeInterval, last: TimeInterval, total: Int)
    func recordingStateDidChange(isRecording: Bool)
    func recordingDidError(_ message: String)
}

@MainActor
final class RecordingCoordinator {
    enum Phase { case idle, armed, lapping, stopping }

    weak var delegate: RecordingCoordinatorDelegate?
    private(set) var phase: Phase = .idle
    private(set) var telemetryFileURL: URL?

    private let location: LocationSampleSource
    private let motion: MotionService
    private let sessionStore: SessionStore
    private let trackStore: TrackStore
    private let now: () -> (wall: Double, uptime: Double)

    private var clock: ClockSync?
    private var writer: TelemetryWriter?
    private var engine: LapTimingEngine?
    private var sessionId: UUID?
    private var currentTrackId: UUID?

    private var lapStartT: SessionTime = 0
    private var lastFixT: SessionTime = 0
    private var lapCoordinates: [CLLocationCoordinate2D] = []
    private var lapSpeeds: [Double] = []
    private var bestLapTime: TimeInterval = 0
    private var lastLapTime: TimeInterval = 0
    private var completedLaps: Int = 0

    // Single serial chain => ordered, drainable persistence across the writer + store actors.
    private var ioChain: Task<Void, Never> = Task {}
    private var reanchorTask: Task<Void, Never>?

    init(location: LocationSampleSource, motion: MotionService, sessionStore: SessionStore,
         trackStore: TrackStore, now: @escaping () -> (wall: Double, uptime: Double)) {
        self.location = location
        self.motion = motion
        self.sessionStore = sessionStore
        self.trackStore = trackStore
        self.now = now
    }

    // MARK: - Public API

    func requestLocationPermission() { location.requestAuthorization() }

    func start(track: TrackModel, userId: String?) {
        guard phase == .idle else { return }

        let id = UUID()
        let c = ClockSync.start(now: now)
        let fileName = "\(id.uuidString).lct"

        let url: URL
        do {
            url = try Self.telemetryFileURL(fileName: fileName)
            let header = TelemetryHeader(formatVersion: 1, sessionUUID: id,
                                         anchorWallEpoch: c.anchorWallEpoch, anchorUptime: c.anchorUptime)
            writer = try TelemetryWriter(fileURL: url, header: header)
        } catch {
            delegate?.recordingDidError("Failed to start telemetry: \(error.localizedDescription)")
            clearSessionRefs()
            return
        }

        clock = c
        sessionId = id
        currentTrackId = track.id
        telemetryFileURL = url

        lapStartT = 0; lastFixT = 0
        lapCoordinates = []; lapSpeeds = []
        bestLapTime = 0; lastLapTime = 0; completedLaps = 0

        if let gate = trackStore.startFinishGate(for: track.id) {
            engine = LapTimingEngine(gate: gate)
        } else {
            engine = nil // needs calibration; the first clean pass arms the gate (see handleGPS)
        }

        ioChain = Task {}
        let store = sessionStore
        let anchorWall = c.anchorWallEpoch, anchorUp = c.anchorUptime
        let trackName = track.name, trackId = track.id, when = Date()
        enqueueIO {
            try? await store.beginSession(id: id, trackId: trackId, trackName: trackName, userId: userId,
                                          fileName: fileName, anchorWallEpoch: anchorWall,
                                          anchorUptime: anchorUp, date: when)
        }

        wireSources()
        location.start(clock: c)
        motion.start(clock: c)
        startReanchorLoop(clock: c)

        phase = .armed
        delegate?.recordingStateDidChange(isRecording: true)
    }

    func stop() async {
        guard phase == .armed || phase == .lapping else { return }
        phase = .stopping
        reanchorTask?.cancel()
        await reanchorTask?.value
        reanchorTask = nil
        location.stop()
        motion.stop()
        await ioChain.value
        phase = .idle
        delegate?.recordingStateDidChange(isRecording: false)
        clearSessionRefs()
    }

    func cancel() async {
        guard phase != .idle else { return }
        phase = .stopping
        reanchorTask?.cancel()
        await reanchorTask?.value
        reanchorTask = nil
        location.stop()
        motion.stop()
        let w = writer
        enqueueIO { await w?.abort() }
        await ioChain.value
        phase = .idle
        delegate?.recordingStateDidChange(isRecording: false)
        clearSessionRefs()
    }

    // MARK: - Source wiring

    private func wireSources() {
        // LocationService delivers on the main run loop -> assumeIsolated keeps handling synchronous & ordered.
        location.onSample = { [weak self] sample in
            MainActor.assumeIsolated { self?.handleGPS(sample) }
        }
        location.onEvent = { [weak self] kind in
            MainActor.assumeIsolated { self?.handleLocationEvent(kind) }
        }
        location.onError = { [weak self] message in
            MainActor.assumeIsolated { self?.delegate?.recordingDidError(message) }
        }
        // MotionService delivers off-main (dedicated queue) -> hop to the main actor.
        motion.onBatch = { [weak self] samples, quality in
            Task { @MainActor in self?.handleMotion(samples, quality) }
        }
    }

    private func handleGPS(_ sample: GPSSample) {
        guard phase == .armed || phase == .lapping else { return }
        lastFixT = sample.t

        let w = writer
        enqueueIO { await w?.appendGPS(sample) }

        let coord = CLLocationCoordinate2D(latitude: sample.latitude, longitude: sample.longitude)
        lapCoordinates.append(coord)
        if sample.speed >= 0 { lapSpeeds.append(sample.speed) }

        let loc = CLLocation(coordinate: coord, altitude: sample.altitude,
                             horizontalAccuracy: sample.horizontalAccuracy,
                             verticalAccuracy: sample.verticalAccuracy,
                             course: sample.course, speed: sample.speed, timestamp: Date())
        delegate?.recordingLiveDidUpdate(lapTime: max(0, sample.t - lapStartT),
                                         speed: max(0, sample.speed), location: loc,
                                         coordinates: lapCoordinates)

        if engine == nil {
            tryCalibrate(with: sample)
            return
        }
        if let crossing = engine!.ingest(sample) {
            handleCrossing(crossing)
        }
    }

    private func handleCrossing(_ crossing: LapCrossing) {
        guard let sid = sessionId else { return }
        let store = sessionStore
        let w = writer
        let (mx, av) = speedStats()
        let endT = crossing.sessionTime
        let startT = lapStartT

        if crossing.isOutLap {
            let outTime = endT - startT
            enqueueIO {
                try? await store.appendLap(sessionId: sid, lapNumber: 0, lapTime: outTime,
                                           startT: startT, endT: endT, isComplete: true, isOutLap: true,
                                           maxSpeed: mx, avgSpeed: av)
            }
            let event = TelemetryEvent(t: endT, kind: .lapCrossing, lapNumber: 0,
                                       flags: lapFlags(isOutLap: true, isComplete: true))
            enqueueIO { await w?.appendEvent(event) }
            lapStartT = endT
            lapCoordinates = []; lapSpeeds = []
            phase = .lapping
        } else {
            let lapNumber = crossing.lapNumber
            let lapTime = endT - startT
            enqueueIO {
                try? await store.appendLap(sessionId: sid, lapNumber: lapNumber, lapTime: lapTime,
                                           startT: startT, endT: endT, isComplete: true, isOutLap: false,
                                           maxSpeed: mx, avgSpeed: av)
            }
            let event = TelemetryEvent(t: endT, kind: .lapCrossing, lapNumber: UInt16(clamping: lapNumber),
                                       flags: lapFlags(isOutLap: false, isComplete: true))
            enqueueIO { await w?.appendEvent(event) }

            lastLapTime = lapTime
            if bestLapTime == 0 || lapTime < bestLapTime { bestLapTime = lapTime }
            completedLaps += 1
            delegate?.recordingDidCompleteLap(number: lapNumber, lapTime: lapTime,
                                              best: bestLapTime, last: lastLapTime, total: completedLaps)
            lapStartT = endT
            lapCoordinates = []; lapSpeeds = []
        }
    }

    private func handleLocationEvent(_ kind: TelemetryEventKind) {
        guard let clock else { return }
        let sessionT = now().uptime - clock.anchorUptime
        let event = TelemetryEvent(t: sessionT, kind: kind, lapNumber: 0, flags: 0)
        let w = writer
        enqueueIO { await w?.appendEvent(event) }
    }

    private func handleMotion(_ samples: [MotionSample], _ quality: QualityRecord) {
        guard phase == .armed || phase == .lapping else { return }
        let w = writer
        enqueueIO { await w?.appendMotionBatch(samples, quality: quality) }
    }

    private func tryCalibrate(with sample: GPSSample) {
        guard let trackId = currentTrackId, sample.speed > 3, sample.course >= 0 else { return }
        trackStore.calibrateStartFinish(trackId: trackId, crossingLat: sample.latitude,
                                        crossingLon: sample.longitude, courseDegrees: sample.course, width: 20)
        if let gate = trackStore.startFinishGate(for: trackId) {
            engine = LapTimingEngine(gate: gate)
        }
    }

    // MARK: - Helpers

    private func speedStats() -> (Double, Double) {
        let mx = lapSpeeds.max() ?? 0
        let av = lapSpeeds.isEmpty ? 0 : lapSpeeds.reduce(0, +) / Double(lapSpeeds.count)
        return (mx, av)
    }

    private func lapFlags(isOutLap: Bool, isComplete: Bool) -> UInt8 {
        (isOutLap ? 0b0000_0001 : 0) | (isComplete ? 0b0000_0010 : 0)
    }

    private func enqueueIO(_ op: @escaping @Sendable () async -> Void) {
        let prev = ioChain
        ioChain = Task { await prev.value; await op() }
    }

    private func startReanchorLoop(clock: ClockSync) {
        let w = writer
        let n = now
        reanchorTask = Task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 30_000_000_000)
                if Task.isCancelled { break }
                await w?.appendReanchor(clock.reanchor(now: n))
            }
        }
    }

    private func clearSessionRefs() {
        writer = nil; engine = nil; clock = nil
        sessionId = nil; currentTrackId = nil; telemetryFileURL = nil
        lapCoordinates = []; lapSpeeds = []
        lapStartT = 0; lastFixT = 0
    }

    private static func telemetryFileURL(fileName: String) throws -> URL {
        let fm = FileManager.default
        let appSupport = try fm.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                    appropriateFor: nil, create: true)
        var dir = appSupport.appendingPathComponent("Telemetry", isDirectory: true)
        if !fm.fileExists(atPath: dir.path) {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? dir.setResourceValues(values)
        }
        return dir.appendingPathComponent(fileName)
    }
}
```

- [ ] **Step 4: Run test to verify it passes**

Run: `xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/RecordingCoordinatorTests/detectsOutLapAndLapsFiringDelegate`
Expected: PASS — the out-lap boundary + laps 1/2/3 fire delegate callbacks and the out-lap + 3 complete lap rows land in `SessionStore`.

- [ ] **Step 5: Commit**
```bash
git add lapCoachAi/Recording/RecordingCoordinator.swift lapCoachAiTests/RecordingCoordinatorTests.swift && git commit -m "feat(recording): RecordingCoordinator wiring — sources to writer/engine/store with per-crossing lap rows"
```

- [ ] **Step 6: Run partial-finalize test to verify it fails**

Run: `xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/RecordingCoordinatorTests/stopFinalizesPartialLapAndSession`
Expected: FAIL — no `isComplete == false` partial row exists and `session.state` is still `"recording"` (Step-3 `stop()` neither writes the in-progress partial lap nor calls `finalizeSession`).

- [ ] **Step 7: Add finalize + cancel-delete (replace `stop()` and `cancel()`)**

In `lapCoachAi/Recording/RecordingCoordinator.swift`, replace the Step-3 `stop()` and `cancel()` with the full versions below. `stop()` now stores the in-progress lap as an incomplete partial, then flushes+finalizes the writer and finalizes the session row; `cancel()` aborts the writer and deletes the `.lct` file (the `state == "recording"` row is intentionally left for recovery — the frozen `SessionStore` has no row delete).

```swift
    func stop() async {
        guard phase == .armed || phase == .lapping else { return }
        let wasLapping = (phase == .lapping)
        phase = .stopping
        reanchorTask?.cancel()
        await reanchorTask?.value
        reanchorTask = nil
        location.stop()
        motion.stop()

        let store = sessionStore
        let w = writer
        let sid = sessionId

        // Finalize any in-progress lap as an incomplete partial (never eligible for best).
        if wasLapping, let sid, lastFixT > lapStartT {
            let lapNumber = completedLaps + 1
            let startT = lapStartT, endT = lastFixT
            let lapTime = endT - startT
            let (mx, av) = speedStats()
            enqueueIO {
                try? await store.appendLap(sessionId: sid, lapNumber: lapNumber, lapTime: lapTime,
                                           startT: startT, endT: endT, isComplete: false, isOutLap: false,
                                           maxSpeed: mx, avgSpeed: av)
            }
            let event = TelemetryEvent(t: endT, kind: .lapCrossing, lapNumber: UInt16(clamping: lapNumber),
                                       flags: lapFlags(isOutLap: false, isComplete: false))
            enqueueIO { await w?.appendEvent(event) }
        }

        enqueueIO {
            try? await w?.flush()
            _ = try? await w?.finalize()
        }

        let best = bestLapTime, total = completedLaps
        if let sid {
            enqueueIO {
                try? await store.finalizeSession(sessionId: sid, totalLaps: total,
                                                 bestLapTime: best, worstThermalState: 0)
            }
        }

        await ioChain.value
        phase = .idle
        delegate?.recordingStateDidChange(isRecording: false)
        clearSessionRefs()
    }

    func cancel() async {
        guard phase != .idle else { return }
        phase = .stopping
        reanchorTask?.cancel()
        await reanchorTask?.value
        reanchorTask = nil
        location.stop()
        motion.stop()

        let w = writer
        let url = telemetryFileURL
        enqueueIO { await w?.abort() }
        await ioChain.value
        // Discard the blob. The frozen SessionStore exposes no row delete, so the "recording"
        // row (now with a missing file) is reclaimed by SessionRecoveryService / orphan cleanup.
        if let url { try? FileManager.default.removeItem(at: url) }

        phase = .idle
        delegate?.recordingStateDidChange(isRecording: false)
        clearSessionRefs()
    }
```

- [ ] **Step 8: Run finalize + cancel tests to verify they pass**

Run: `xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/RecordingCoordinatorTests/stopFinalizesPartialLapAndSession -only-testing:lapCoachAiTests/RecordingCoordinatorTests/cancelAbortsAndDeletesFile`
Expected: PASS — `stop()` writes the incomplete partial lap and finalizes the session (`state == "complete"`, `totalLaps == 3`, `bestLapTime > 0`); `cancel()` aborts and removes the `.lct` file, finalizes nothing, and leaves the row `"recording"`.

- [ ] **Step 9: Commit**
```bash
git add lapCoachAi/Recording/RecordingCoordinator.swift && git commit -m "feat(recording): finalize partial lap + writer/session on stop, abort+delete blob on cancel"
```

---

Notes for the executor (not steps): `MotionService` live capture and the ~30 s reanchor loop are hardware/timer-dependent and are not unit-exercised here (the stub `MotionService()` is inert on the simulator; the reanchor loop's first tick is 30 s out, past every test's `stop()`); their correctness is covered by Task 10 and the on-device checklist (spec §13). Device verification for this coordinator: run a real mounted session, confirm the out-lap is excluded from best, laps increment on each start/finish crossing, `stop()` mid-lap stores an incomplete partial that does not become best, and a `.lct` file appears under `Application Support/Telemetry/` and is removed after `cancel()`.


### Task 13: SessionRecoveryService (crash-recovery lap rebuild)

**Files:**
- Create: `lapCoachAi/Services/SessionRecoveryService.swift`
- Test: `lapCoachAiTests/SessionRecoveryTests.swift`

**Interfaces:**
- Consumes:
  - `typealias SessionTime = Double`, `struct GPSSample`, `struct GateLine`, `struct LapCrossing`, `struct TelemetryHeader` (Task 3)
  - `struct LapTimingEngine { init(gate: GateLine, ...); mutating func ingest(_ fix: GPSSample) -> LapCrossing? }` (Task 7)
  - `final class TelemetryReader { init(fileURL: URL) throws; func allGPS() -> [GPSSample] }` (Task 5)
  - `actor TelemetryWriter { init(fileURL: URL, header: TelemetryHeader) throws; func appendGPS(_ s: GPSSample); func flush() throws }` (Task 4 — test only)
  - `@MainActor final class TrackStore { func seedSampleTracksIfNeeded(); func allTracks() -> [TrackModel]; func startFinishGate(for trackId: UUID) -> GateLine?; func calibrateStartFinish(trackId: UUID, crossingLat: Double, crossingLon: Double, courseDegrees: Double, width: Double) }` (Task 8)
  - `struct RecoverableSession: Sendable { var id: UUID; var fileName: String; var trackId: UUID? }` and `@ModelActor actor SessionStore` methods `recoverableSessions() throws -> [RecoverableSession]`, `beginSession(...)`, `appendLap(sessionId:lapNumber:lapTime:startT:endT:isComplete:isOutLap:maxSpeed:avgSpeed:) throws`, `finalizeSession(sessionId:totalLaps:bestLapTime:worstThermalState:) throws`, `markRecovered(sessionId:) throws`, `deleteOrphanTelemetry(olderThan:knownFileNames:) throws` (Task 11). **Assumption used:** `deleteOrphanTelemetry` protects every file referenced by an existing row internally and treats `knownFileNames` as *additional* names to keep; this task passes the just-recovered file names.
  - SwiftData models `LapSession`/`LapData` (+ Task 2 fields `state`, `startT`, `endT`, `isComplete`, `isOutLap`, `totalLaps`, `bestLapTime`), `TrackModel`, `TrackGate`.
- Produces:
  - `struct RebuiltLap: Equatable { var lapNumber: Int; var startT: SessionTime; var endT: SessionTime; var lapTime: TimeInterval; var isComplete: Bool; var isOutLap: Bool; var maxSpeed: Double; var avgSpeed: Double }`
  - `SessionRecoveryService.assembleLaps(crossings: [LapCrossing], gps: [GPSSample]) -> [RebuiltLap]`
  - `SessionRecoveryService.speedStats(gps: [GPSSample], from: SessionTime, to: SessionTime) -> (max: Double, avg: Double)`
  - `SessionRecoveryService.replay(gps: [GPSSample], gate: GateLine) -> [LapCrossing]`
  - `SessionRecoveryService.rebuildLaps(from gps: [GPSSample], gate: GateLine) -> [RebuiltLap]`
  - `SessionRecoveryService.init(sessionStore: SessionStore, trackStore: TrackStore, telemetryDirectory: URL)`
  - `func recover() async`

---

- [ ] **Step 1: Write the failing test (pure lap assembly)**

Create `lapCoachAiTests/SessionRecoveryTests.swift`:

```swift
// SessionRecoveryTests.swift
// LapCoachAI - crash-recovery lap rebuild tests.

import Testing
@testable import lapCoachAi

@Suite struct SessionRecoveryTests {

    @Test func assembleLapsMapsCrossingsToLaps() {
        // 101 fixes at 1 Hz (t = 0...100); speed cycles so max > avg within a lap.
        var gps: [GPSSample] = []
        for i in 0...100 {
            gps.append(GPSSample(t: Double(i),
                                 latitude: 0, longitude: 0, altitude: 0,
                                 speed: Double(i % 20) + 5, speedAccuracy: 1,
                                 course: 0, courseAccuracy: 1,
                                 horizontalAccuracy: 5, verticalAccuracy: 5))
        }
        let crossings = [
            LapCrossing(sessionTime: 20, lapNumber: 0, isOutLap: true),
            LapCrossing(sessionTime: 60, lapNumber: 1, isOutLap: false),
            LapCrossing(sessionTime: 95, lapNumber: 2, isOutLap: false),
        ]

        let laps = SessionRecoveryService.assembleLaps(crossings: crossings, gps: gps)

        // out-lap + lap 1 + lap 2 + in-progress partial
        #expect(laps.count == 4)

        #expect(laps[0].lapNumber == 0)
        #expect(laps[0].isOutLap == true)
        #expect(laps[0].isComplete == true)
        #expect(laps[0].startT == 0)
        #expect(laps[0].endT == 20)
        #expect(abs(laps[0].lapTime - 20) < 1e-9)

        #expect(laps[1].lapNumber == 1)
        #expect(laps[1].isOutLap == false)
        #expect(laps[1].isComplete == true)
        #expect(laps[1].startT == 20)
        #expect(laps[1].endT == 60)
        #expect(abs(laps[1].lapTime - 40) < 1e-9)

        #expect(laps[2].lapNumber == 2)
        #expect(laps[2].startT == 60)
        #expect(laps[2].endT == 95)
        #expect(laps[2].isComplete == true)

        // partial tail: samples after the last crossing, never completed
        #expect(laps[3].lapNumber == 3)
        #expect(laps[3].isOutLap == false)
        #expect(laps[3].isComplete == false)
        #expect(laps[3].startT == 95)
        #expect(laps[3].endT == 100)

        // speed stats come from the lap's GPS slice
        #expect(laps[1].maxSpeed > 0)
        #expect(laps[1].avgSpeed > 0)
        #expect(laps[1].maxSpeed >= laps[1].avgSpeed)

        // no crossings -> no laps
        #expect(SessionRecoveryService.assembleLaps(crossings: [], gps: gps).isEmpty)
    }
}
```

- [ ] **Step 2: Run test to verify it fails**
Run: `xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/SessionRecoveryTests/assembleLapsMapsCrossingsToLaps`
Expected: FAIL — `SessionRecoveryService` and `RebuiltLap` are not defined (compile error).

- [ ] **Step 3: Write minimal implementation (pure assembly)**

Create `lapCoachAi/Services/SessionRecoveryService.swift`:

```swift
// SessionRecoveryService.swift
// LapCoachAI - Rebuilds an unfinalized session's laps on launch by replaying
// LapTimingEngine over its persisted .lct telemetry (design spec §8, §6.1).

import Foundation

/// A lap reconstructed from stored telemetry during crash recovery.
struct RebuiltLap: Equatable {
    var lapNumber: Int
    var startT: SessionTime
    var endT: SessionTime
    var lapTime: TimeInterval
    var isComplete: Bool
    var isOutLap: Bool
    var maxSpeed: Double   // m/s, from the lap's GPS slice
    var avgSpeed: Double   // m/s, from the lap's GPS slice
}

final class SessionRecoveryService {

    // MARK: - Pure lap assembly (geometry-independent)

    /// Turn an ordered crossing list into laps. The out-lap spans the first stored
    /// fix to the first crossing; each later crossing closes a lap; any samples after
    /// the last crossing form the in-progress partial (isComplete == false).
    /// `gps` must be in ascending time order (as `TelemetryReader.allGPS()` returns).
    static func assembleLaps(crossings: [LapCrossing], gps: [GPSSample]) -> [RebuiltLap] {
        guard let firstT = gps.first?.t else { return [] }
        var laps: [RebuiltLap] = []
        var lapStart = firstT
        for crossing in crossings {
            let stats = speedStats(gps: gps, from: lapStart, to: crossing.sessionTime)
            laps.append(RebuiltLap(lapNumber: crossing.lapNumber,
                                   startT: lapStart,
                                   endT: crossing.sessionTime,
                                   lapTime: crossing.sessionTime - lapStart,
                                   isComplete: true,
                                   isOutLap: crossing.isOutLap,
                                   maxSpeed: stats.max,
                                   avgSpeed: stats.avg))
            lapStart = crossing.sessionTime
        }
        if let last = crossings.last, let lastT = gps.last?.t, lastT > last.sessionTime {
            let stats = speedStats(gps: gps, from: last.sessionTime, to: lastT)
            laps.append(RebuiltLap(lapNumber: last.lapNumber + 1,
                                   startT: last.sessionTime,
                                   endT: lastT,
                                   lapTime: lastT - last.sessionTime,
                                   isComplete: false,
                                   isOutLap: false,
                                   maxSpeed: stats.max,
                                   avgSpeed: stats.avg))
        }
        return laps
    }

    /// Max and mean of valid (speed >= 0) GPS speeds within the inclusive [from, to] window.
    static func speedStats(gps: [GPSSample], from: SessionTime, to: SessionTime) -> (max: Double, avg: Double) {
        let slice = gps.filter { $0.t >= from && $0.t <= to && $0.speed >= 0 }
        guard !slice.isEmpty else { return (0, 0) }
        let maxSpeed = slice.reduce(0.0) { Swift.max($0, $1.speed) }
        let sum = slice.reduce(0.0) { $0 + $1.speed }
        return (maxSpeed, sum / Double(slice.count))
    }
}
```

- [ ] **Step 4: Run test to verify it passes**
Run: `xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/SessionRecoveryTests/assembleLapsMapsCrossingsToLaps`
Expected: PASS

- [ ] **Step 5: Commit**
```bash
git add lapCoachAi/Services/SessionRecoveryService.swift lapCoachAiTests/SessionRecoveryTests.swift && git commit -m "feat(recording): rebuild laps from crossings (SessionRecoveryService.assembleLaps)"
```

---

- [ ] **Step 6: Write the failing test (end-to-end recovery)**

Replace `lapCoachAiTests/SessionRecoveryTests.swift` with the full file below (adds the synthetic-loop generator and the on-disk recovery test):

```swift
// SessionRecoveryTests.swift
// LapCoachAI - crash-recovery lap rebuild tests.

import Testing
import Foundation
import SwiftData
@testable import lapCoachAi

@Suite struct SessionRecoveryTests {

    @Test func assembleLapsMapsCrossingsToLaps() {
        // 101 fixes at 1 Hz (t = 0...100); speed cycles so max > avg within a lap.
        var gps: [GPSSample] = []
        for i in 0...100 {
            gps.append(GPSSample(t: Double(i),
                                 latitude: 0, longitude: 0, altitude: 0,
                                 speed: Double(i % 20) + 5, speedAccuracy: 1,
                                 course: 0, courseAccuracy: 1,
                                 horizontalAccuracy: 5, verticalAccuracy: 5))
        }
        let crossings = [
            LapCrossing(sessionTime: 20, lapNumber: 0, isOutLap: true),
            LapCrossing(sessionTime: 60, lapNumber: 1, isOutLap: false),
            LapCrossing(sessionTime: 95, lapNumber: 2, isOutLap: false),
        ]

        let laps = SessionRecoveryService.assembleLaps(crossings: crossings, gps: gps)

        // out-lap + lap 1 + lap 2 + in-progress partial
        #expect(laps.count == 4)

        #expect(laps[0].lapNumber == 0)
        #expect(laps[0].isOutLap == true)
        #expect(laps[0].isComplete == true)
        #expect(laps[0].startT == 0)
        #expect(laps[0].endT == 20)
        #expect(abs(laps[0].lapTime - 20) < 1e-9)

        #expect(laps[1].lapNumber == 1)
        #expect(laps[1].isOutLap == false)
        #expect(laps[1].isComplete == true)
        #expect(laps[1].startT == 20)
        #expect(laps[1].endT == 60)
        #expect(abs(laps[1].lapTime - 40) < 1e-9)

        #expect(laps[2].lapNumber == 2)
        #expect(laps[2].startT == 60)
        #expect(laps[2].endT == 95)
        #expect(laps[2].isComplete == true)

        // partial tail: samples after the last crossing, never completed
        #expect(laps[3].lapNumber == 3)
        #expect(laps[3].isOutLap == false)
        #expect(laps[3].isComplete == false)
        #expect(laps[3].startT == 95)
        #expect(laps[3].endT == 100)

        // speed stats come from the lap's GPS slice
        #expect(laps[1].maxSpeed > 0)
        #expect(laps[1].avgSpeed > 0)
        #expect(laps[1].maxSpeed >= laps[1].avgSpeed)

        // no crossings -> no laps
        #expect(SessionRecoveryService.assembleLaps(crossings: [], gps: gps).isEmpty)
    }

    @Test @MainActor func recoveryRebuildsLapsAndMarksRecovered() async throws {
        // In-memory SwiftData stack with the V2 schema.
        let schema = Schema([LapSession.self, LapData.self, TrackModel.self, TrackGate.self])
        let container = try ModelContainer(for: schema,
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let store = SessionStore(modelContainer: container)
        let trackStore = TrackStore(context: container.mainContext)

        // A track with a calibrated start/finish gate centred on (0,0), crossing course = north.
        trackStore.seedSampleTracksIfNeeded()
        let track = try #require(trackStore.allTracks().first)
        trackStore.calibrateStartFinish(trackId: track.id,
                                        crossingLat: 0, crossingLon: 0,
                                        courseDegrees: 0, width: 30)
        let gate = try #require(trackStore.startFinishGate(for: track.id))

        // Isolated telemetry directory for this test.
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("RecoveryTest-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        // Write a partial (un-finalised) .lct: 3 gate crossings then a stop mid-lap.
        let sessionId = UUID()
        let fileName = "\(sessionId.uuidString).lct"
        let fileURL = dir.appendingPathComponent(fileName)
        let header = TelemetryHeader(formatVersion: 1,
                                     sessionUUID: sessionId,
                                     anchorWallEpoch: 1_700_000_000,
                                     anchorUptime: 1_000)
        let fixes = makeLoopStream()
        let writer = try TelemetryWriter(fileURL: fileURL, header: header)
        for fix in fixes { await writer.appendGPS(fix) }
        try await writer.flush()
        // No finalize() — simulates a crash mid-session.

        // A "recording" row, as written at Start.
        try await store.beginSession(id: sessionId,
                                     trackId: track.id,
                                     trackName: track.name,
                                     userId: nil,
                                     fileName: fileName,
                                     anchorWallEpoch: 1_700_000_000,
                                     anchorUptime: 1_000,
                                     date: Date())

        // Recover.
        let recovery = SessionRecoveryService(sessionStore: store,
                                              trackStore: trackStore,
                                              telemetryDirectory: dir)
        await recovery.recover()

        // Reference: the same replay a live run would have produced over the same fixes.
        let reader = try TelemetryReader(fileURL: fileURL)
        let expected = SessionRecoveryService.rebuildLaps(from: reader.allGPS(), gate: gate)
        #expect(expected.count == 4)                                        // out + lap1 + lap2 + partial
        #expect(expected.first?.isOutLap == true)
        #expect(expected.last?.isComplete == false)
        #expect(expected.filter { $0.isComplete && !$0.isOutLap }.count == 2)

        // The recovered session, read through a fresh context so caches can't hide the write.
        let verify = ModelContext(container)
        let all = try verify.fetch(FetchDescriptor<LapSession>(
            predicate: #Predicate { $0.id == sessionId }))
        let saved = try #require(all.first)
        #expect(saved.state == "recovered")
        #expect(saved.totalLaps == 2)

        // Persisted laps are identical to the reference replay.
        let rows = saved.lapData.sorted { $0.lapNumber < $1.lapNumber }
        #expect(rows.count == expected.count)
        for (row, exp) in zip(rows, expected) {
            #expect(row.lapNumber == exp.lapNumber)
            #expect(row.isOutLap == exp.isOutLap)
            #expect(row.isComplete == exp.isComplete)
            #expect(abs((row.startT ?? .nan) - exp.startT) < 1e-6)
            #expect(abs((row.endT ?? .nan) - exp.endT) < 1e-6)
            #expect(abs(row.lapTime - exp.lapTime) < 1e-6)
            #expect(abs(row.maxSpeed - exp.maxSpeed) < 1e-6)
            #expect(abs(row.avgSpeed - exp.avgSpeed) < 1e-6)
        }

        // Best lap comes only from complete, non-out laps.
        let bestComplete = min(expected[1].lapTime, expected[2].lapTime)
        #expect(abs(saved.bestLapTime - bestComplete) < 1e-6)
    }
}

// MARK: - Synthetic multi-lap GPS stream

/// A kart driving 3 full loops (each crossing a north-facing start/finish gate at (0,0))
/// followed by a stop mid-lap. Produces exactly 3 gate crossings -> out-lap + 2 laps + partial.
/// Built in a local metres frame at the equator (lat0 = lon0 = 0, so cos(lat) = 1).
private func makeLoopStream() -> [GPSSample] {
    let m = 1.0 / 111_320.0   // metres -> degrees at the equator
    var fixes: [GPSSample] = []
    var t = 0.0

    func bearing(_ dN: Double, _ dE: Double) -> Double {
        let deg = atan2(dE, dN) * 180 / .pi
        return deg < 0 ? deg + 360 : deg
    }

    // Append 1 Hz fixes along a straight metres segment at constant speed.
    func drive(fromN: Double, fromE: Double, toN: Double, toE: Double, speed: Double) {
        let dN = toN - fromN
        let dE = toE - fromE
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
                                   altitude: 12,
                                   speed: speed,
                                   speedAccuracy: 1,
                                   course: course,
                                   courseAccuracy: 5,
                                   horizontalAccuracy: 6,
                                   verticalAccuracy: 6))
        }
    }

    // One loop: north across the gate (lon 0), then a rectangle that never re-crosses the segment.
    func loop() {
        drive(fromN: -140, fromE: 0,   toN: 160,  toE: 0,   speed: 15) // north over gate (crosses lat 0 at lon 0)
        drive(fromN: 160,  fromE: 0,   toN: 160,  toE: 150, speed: 15) // east  (lat 160 m, north of gate)
        drive(fromN: 160,  fromE: 150, toN: -140, toE: 150, speed: 15) // south (lon 150 m, misses the segment)
        drive(fromN: -140, fromE: 150, toN: -140, toE: 0,   speed: 15) // west  (lat -140 m, south of gate)
    }

    drive(fromN: -340, fromE: 0, toN: -140, toE: 0, speed: 15) // pit approach, all south of the gate
    loop()  // crossing #1 -> closes out-lap (lapNumber 0, isOutLap)
    loop()  // crossing #2 -> closes lap 1
    loop()  // crossing #3 -> closes lap 2
    drive(fromN: -140, fromE: 0, toN: -40, toE: 0, speed: 15) // partial lap 3: stops short of the gate

    return fixes
}
```

- [ ] **Step 7: Run test to verify it fails**
Run: `xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/SessionRecoveryTests/recoveryRebuildsLapsAndMarksRecovered`
Expected: FAIL — `SessionRecoveryService` has no `init(sessionStore:trackStore:telemetryDirectory:)`, `recover()`, or `rebuildLaps(from:gate:)` (compile error).

- [ ] **Step 8: Write minimal implementation (replay + orchestration)**

Replace `lapCoachAi/Services/SessionRecoveryService.swift` with the full version below (adds the engine replay, stored dependencies, and the `recover()` launch entry point):

```swift
// SessionRecoveryService.swift
// LapCoachAI - Rebuilds an unfinalized session's laps on launch by replaying
// LapTimingEngine over its persisted .lct telemetry (design spec §8, §6.1).

import Foundation

/// A lap reconstructed from stored telemetry during crash recovery.
struct RebuiltLap: Equatable {
    var lapNumber: Int
    var startT: SessionTime
    var endT: SessionTime
    var lapTime: TimeInterval
    var isComplete: Bool
    var isOutLap: Bool
    var maxSpeed: Double   // m/s, from the lap's GPS slice
    var avgSpeed: Double   // m/s, from the lap's GPS slice
}

final class SessionRecoveryService {

    private let sessionStore: SessionStore
    private let trackStore: TrackStore
    private let telemetryDirectory: URL

    /// Orphan .lct files with no owning row are swept after this age (spec §8: 7 days).
    private let orphanAge: TimeInterval = 7 * 24 * 60 * 60

    init(sessionStore: SessionStore, trackStore: TrackStore, telemetryDirectory: URL) {
        self.sessionStore = sessionStore
        self.trackStore = trackStore
        self.telemetryDirectory = telemetryDirectory
    }

    // MARK: - Launch entry point

    /// Rebuild every session left in state == "recording", then sweep orphan blobs.
    func recover() async {
        let sessions: [RecoverableSession]
        do {
            sessions = try await sessionStore.recoverableSessions()
        } catch {
            print("SessionRecovery: could not list recoverable sessions: \(error)")
            return
        }

        for session in sessions {
            await recoverOne(session)
        }

        let known = Set(sessions.map { $0.fileName })
        do {
            try await sessionStore.deleteOrphanTelemetry(olderThan: orphanAge, knownFileNames: known)
        } catch {
            print("SessionRecovery: orphan sweep failed: \(error)")
        }
    }

    private func recoverOne(_ session: RecoverableSession) async {
        let fileURL = telemetryDirectory.appendingPathComponent(session.fileName)

        let reader: TelemetryReader
        do {
            reader = try TelemetryReader(fileURL: fileURL)
        } catch {
            print("SessionRecovery: cannot open \(session.fileName): \(error); saving with no laps.")
            await finalizeWithNoLaps(session.id)
            return
        }

        let gps = reader.allGPS()

        guard let trackId = session.trackId,
              let gate = await trackStore.startFinishGate(for: trackId) else {
            print("SessionRecovery: no calibrated gate for \(session.id); saving with no laps.")
            await finalizeWithNoLaps(session.id)
            return
        }

        let laps = SessionRecoveryService.rebuildLaps(from: gps, gate: gate)

        var completeLaps = 0
        var best = Double.greatestFiniteMagnitude
        for lap in laps {
            do {
                try await sessionStore.appendLap(sessionId: session.id,
                                                 lapNumber: lap.lapNumber,
                                                 lapTime: lap.lapTime,
                                                 startT: lap.startT,
                                                 endT: lap.endT,
                                                 isComplete: lap.isComplete,
                                                 isOutLap: lap.isOutLap,
                                                 maxSpeed: lap.maxSpeed,
                                                 avgSpeed: lap.avgSpeed)
            } catch {
                print("SessionRecovery: appendLap \(lap.lapNumber) failed: \(error)")
            }
            if lap.isComplete && !lap.isOutLap {
                completeLaps += 1
                if lap.lapTime > 0 { best = Swift.min(best, lap.lapTime) }
            }
        }

        let bestLapTime = best == .greatestFiniteMagnitude ? 0 : best
        do {
            try await sessionStore.finalizeSession(sessionId: session.id,
                                                   totalLaps: completeLaps,
                                                   bestLapTime: bestLapTime,
                                                   worstThermalState: 0)
            try await sessionStore.markRecovered(sessionId: session.id)
        } catch {
            print("SessionRecovery: finalize/mark \(session.id) failed: \(error)")
        }
    }

    private func finalizeWithNoLaps(_ id: UUID) async {
        do {
            try await sessionStore.finalizeSession(sessionId: id, totalLaps: 0, bestLapTime: 0, worstThermalState: 0)
            try await sessionStore.markRecovered(sessionId: id)
        } catch {
            print("SessionRecovery: finalize-no-laps \(id) failed: \(error)")
        }
    }

    // MARK: - Engine replay (pure)

    /// Feed every stored fix through the timing engine in time order, collecting crossings.
    /// Same engine, same gate as the live path -> recovery reproduces the live result.
    static func replay(gps: [GPSSample], gate: GateLine) -> [LapCrossing] {
        var engine = LapTimingEngine(gate: gate)
        var crossings: [LapCrossing] = []
        for fix in gps {
            if let crossing = engine.ingest(fix) {
                crossings.append(crossing)
            }
        }
        return crossings
    }

    /// Full rebuild: replay the fixes, then assemble laps from the crossings.
    static func rebuildLaps(from gps: [GPSSample], gate: GateLine) -> [RebuiltLap] {
        assembleLaps(crossings: replay(gps: gps, gate: gate), gps: gps)
    }

    // MARK: - Pure lap assembly (geometry-independent)

    /// Turn an ordered crossing list into laps. The out-lap spans the first stored
    /// fix to the first crossing; each later crossing closes a lap; any samples after
    /// the last crossing form the in-progress partial (isComplete == false).
    /// `gps` must be in ascending time order (as `TelemetryReader.allGPS()` returns).
    static func assembleLaps(crossings: [LapCrossing], gps: [GPSSample]) -> [RebuiltLap] {
        guard let firstT = gps.first?.t else { return [] }
        var laps: [RebuiltLap] = []
        var lapStart = firstT
        for crossing in crossings {
            let stats = speedStats(gps: gps, from: lapStart, to: crossing.sessionTime)
            laps.append(RebuiltLap(lapNumber: crossing.lapNumber,
                                   startT: lapStart,
                                   endT: crossing.sessionTime,
                                   lapTime: crossing.sessionTime - lapStart,
                                   isComplete: true,
                                   isOutLap: crossing.isOutLap,
                                   maxSpeed: stats.max,
                                   avgSpeed: stats.avg))
            lapStart = crossing.sessionTime
        }
        if let last = crossings.last, let lastT = gps.last?.t, lastT > last.sessionTime {
            let stats = speedStats(gps: gps, from: last.sessionTime, to: lastT)
            laps.append(RebuiltLap(lapNumber: last.lapNumber + 1,
                                   startT: last.sessionTime,
                                   endT: lastT,
                                   lapTime: lastT - last.sessionTime,
                                   isComplete: false,
                                   isOutLap: false,
                                   maxSpeed: stats.max,
                                   avgSpeed: stats.avg))
        }
        return laps
    }

    /// Max and mean of valid (speed >= 0) GPS speeds within the inclusive [from, to] window.
    static func speedStats(gps: [GPSSample], from: SessionTime, to: SessionTime) -> (max: Double, avg: Double) {
        let slice = gps.filter { $0.t >= from && $0.t <= to && $0.speed >= 0 }
        guard !slice.isEmpty else { return (0, 0) }
        let maxSpeed = slice.reduce(0.0) { Swift.max($0, $1.speed) }
        let sum = slice.reduce(0.0) { $0 + $1.speed }
        return (maxSpeed, sum / Double(slice.count))
    }
}
```

- [ ] **Step 9: Run test to verify it passes**
Run: `xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/SessionRecoveryTests/recoveryRebuildsLapsAndMarksRecovered`
Expected: PASS — recovery reads the partial `.lct`, replays the engine over `allGPS()`, writes 4 `LapData` rows (out-lap + 2 complete laps + 1 partial) identical to the reference `rebuildLaps`, and the row is `state == "recovered"` with `totalLaps == 2`.

- [ ] **Step 10: Commit**
```bash
git add lapCoachAi/Services/SessionRecoveryService.swift lapCoachAiTests/SessionRecoveryTests.swift && git commit -m "feat(recording): crash-recovery replay + persistence in SessionRecoveryService"
```

### Task 14: SessionViewModel presentation facade + legacy removal

**Files:**
- Modify: `lapCoachAi/ViewModels/SessionViewModel.swift` (full rewrite — becomes a thin `RecordingCoordinatorDelegate` facade; deletes Phase‑1A mock methods, the `CLLocationManager`/geofence/`Timer` internals, and the `saveSession` double‑insert; adds a `TrackModel` display extension)
- Modify: `lapCoachAi/Views/RecordSessionView.swift` (retype the track surface from `Track` → `TrackModel`; source the picker from `sessionViewModel.availableTracks`; use the new display helpers) — required so the app still compiles once `selectedTrack` becomes `TrackModel?`
- Delete: `lapCoachAi/Services/GPSService.swift` (dead second `CLLocationManager` owner)
- Test: `lapCoachAiTests/SessionViewModelTests.swift`

**Preconditions (from earlier tasks):** Task 2 added `TrackModel`; Tasks 8–12 added `TrackStore`, `LocationService`(`LocationSampleSource`), `MotionService`, `SessionStore`, `RecordingCoordinator`/`RecordingCoordinatorDelegate`.

**⚠️ Do this first (blocking), before any code step below:** perform Task 15's Step 3 now — move `StatCard` verbatim into `lapCoachAi/Views/Components/StatCard.swift` and delete the orphaned `lapCoachAi/Views/LiveRecordingView.swift`. That view is compiled by the file-system-synchronized target and reads `sessionViewModel.selectedTrack?.startCoordinate`; leaving it in place breaks this task's build check the moment `selectedTrack` becomes `TrackModel?` (which has no `startCoordinate`). Commit that move/delete on its own, then continue. After it, `RecordSessionView.swift` is the **only** remaining view bound to the changed `selectedTrack` / `startSession(for:)` surface, and Task 15's Step 3 becomes a no-op verification.

**Interfaces:**
- Consumes:
  - `@MainActor final class RecordingCoordinator` — `init(location: LocationSampleSource, motion: MotionService, sessionStore: SessionStore, trackStore: TrackStore, now: @escaping () -> (wall: Double, uptime: Double))`, `weak var delegate: RecordingCoordinatorDelegate?`, `func requestLocationPermission()`, `func start(track: TrackModel, userId: String?)`, `func stop() async`, `func cancel() async`
  - `@MainActor protocol RecordingCoordinatorDelegate: AnyObject` — `recordingLiveDidUpdate(lapTime:speed:location:coordinates:)`, `recordingDidCompleteLap(number:lapTime:best:last:total:)`, `recordingStateDidChange(isRecording:)`, `recordingDidError(_:)`
  - `LocationService()` (conforms to `LocationSampleSource`); `MotionService()`; `@ModelActor actor SessionStore` synthesized `init(modelContainer: ModelContainer)`; `@MainActor final class TrackStore` — `init(context: ModelContext)`, `seedSampleTracksIfNeeded()`, `allTracks() -> [TrackModel]`
  - `TrackModel` fields `id: UUID`, `name: String`, `legacyStartLat: Double?`, `legacyStartLon: Double?`
  - `FirebaseManager.shared.userId -> String?`; `PersistenceController.shared.container` (`ModelContainer`)
- Produces:
  - `@MainActor final class SessionViewModel: ObservableObject, RecordingCoordinatorDelegate` with the unchanged bound surface: `currentSession`, `allSessions`, `isRecording`, `errorMessage`, `selectedTrack: TrackModel?`, `availableTracks: [TrackModel]`, `currentLapTime`, `bestLapTime`, `lastLapTime`, `totalLaps`, `lapCoordinates`, `currentSpeed`, `currentLocation`, computed `deltaVsBest`; methods `loadTracks()`, `requestLocationPermission()`, `startSession(for: TrackModel)`, `stopSession()`, `saveSession() async`, `cancelSession()`, `fetchAllSessions()` (userId‑filtered), `getBestOverallLapTime() -> Double?`, `deleteSession(_:)`, `clearError()`
  - `extension TrackModel { var displayCoordinate: CLLocationCoordinate2D; var displayLocation: CLLocation? }`

- [ ] **Step 1: Write the failing test**

Create `lapCoachAiTests/SessionViewModelTests.swift`:
```swift
//  SessionViewModelTests.swift
//  lapCoachAiTests
//
//  Verifies SessionViewModel mirrors RecordingCoordinator delegate callbacks
//  into its published UI surface. The coordinator is simulated by driving the
//  RecordingCoordinatorDelegate methods directly (the injection seam), so the
//  test needs no live GPS / motion / persistent store.

import Testing
import CoreLocation
@testable import lapCoachAi

@MainActor
@Suite struct SessionViewModelTests {

    @Test func lapCompletionUpdatesPublishedState() {
        let vm = SessionViewModel()
        #expect(vm.totalLaps == 0)
        #expect(vm.bestLapTime == 0)
        #expect(vm.lastLapTime == 0)

        vm.recordingDidCompleteLap(number: 1, lapTime: 45.2, best: 45.2, last: 45.2, total: 1)

        #expect(vm.totalLaps == 1)
        #expect(vm.bestLapTime == 45.2)
        #expect(vm.lastLapTime == 45.2)

        vm.recordingDidCompleteLap(number: 2, lapTime: 44.1, best: 44.1, last: 44.1, total: 2)

        #expect(vm.totalLaps == 2)
        #expect(vm.bestLapTime == 44.1)
        #expect(vm.lastLapTime == 44.1)
    }

    @Test func liveUpdateMirrorsAndComputesDelta() {
        let vm = SessionViewModel()
        vm.recordingDidCompleteLap(number: 1, lapTime: 44.0, best: 44.0, last: 44.0, total: 1)

        let coords = [
            CLLocationCoordinate2D(latitude: 24.9261, longitude: 67.0928),
            CLLocationCoordinate2D(latitude: 24.9262, longitude: 67.0929)
        ]
        let loc = CLLocation(latitude: 24.9262, longitude: 67.0929)

        vm.recordingLiveDidUpdate(lapTime: 45.0, speed: 30.5, location: loc, coordinates: coords)

        #expect(vm.currentLapTime == 45.0)
        #expect(vm.currentSpeed == 30.5)
        #expect(vm.lapCoordinates.count == 2)
        #expect(abs((vm.currentLocation?.coordinate.latitude ?? 0) - 24.9262) < 1e-6)
        #expect(abs(vm.deltaVsBest - 1.0) < 1e-4)   // 45.0 running vs 44.0 best
    }

    @Test func stateChangeAndErrorMirror() {
        let vm = SessionViewModel()

        #expect(vm.isRecording == false)
        vm.recordingStateDidChange(isRecording: true)
        #expect(vm.isRecording == true)
        vm.recordingStateDidChange(isRecording: false)
        #expect(vm.isRecording == false)

        vm.recordingDidError("GPS permission denied")
        #expect(vm.errorMessage == "GPS permission denied")

        vm.clearError()
        #expect(vm.errorMessage == nil)
    }

    @Test func deltaIsZeroWithoutBest() {
        let vm = SessionViewModel()
        vm.recordingLiveDidUpdate(lapTime: 12.5, speed: 10, location: nil, coordinates: [])
        #expect(vm.deltaVsBest == 0)
    }
}
```

- [ ] **Step 2: Run test to verify it fails**
Run: `xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/SessionViewModelTests`
Expected: FAIL — compile error: `value of type 'SessionViewModel' has no member 'recordingDidCompleteLap'` / `'recordingLiveDidUpdate'` (the current view model does not conform to `RecordingCoordinatorDelegate`).

- [ ] **Step 3: Write minimal implementation**

**3a.** Replace the entire contents of `lapCoachAi/ViewModels/SessionViewModel.swift`:
```swift
// SessionViewModel.swift
// LapCoachAI - Presentation facade over RecordingCoordinator.
// Mirrors coordinator callbacks into the @Published surface the SwiftUI views bind to.
// Owns no CLLocationManager/Timer/geofence: recording lives in RecordingCoordinator.

import Foundation
import Combine
import SwiftUI
import SwiftData
import CoreLocation

@MainActor
final class SessionViewModel: ObservableObject, RecordingCoordinatorDelegate {

    // MARK: - Published UI surface (bound by the views)

    @Published private(set) var currentSession: LapSession?
    @Published private(set) var allSessions: [LapSession] = []
    @Published var isRecording: Bool = false
    @Published var errorMessage: String?

    @Published var selectedTrack: TrackModel?
    @Published private(set) var availableTracks: [TrackModel] = []

    @Published var currentLapTime: Double = 0.0
    @Published var bestLapTime: Double = 0.0
    @Published var lastLapTime: Double = 0.0
    @Published var totalLaps: Int = 0
    @Published var lapCoordinates: [CLLocationCoordinate2D] = []
    @Published var currentSpeed: Double = 0.0
    @Published var currentLocation: CLLocation?

    /// Delta of the running lap vs the session best (0 until a best exists).
    var deltaVsBest: Double {
        guard bestLapTime > 0 else { return 0 }
        return currentLapTime - bestLapTime
    }

    // MARK: - Recording stack (built lazily so the VM is cheap to construct/test)

    private var coordinator: RecordingCoordinator?
    private var trackStore: TrackStore?
    private var isConfigured = false

    init() {}

    private var mainContext: ModelContext {
        PersistenceController.shared.container.mainContext
    }

    private func ensureConfigured() {
        guard !isConfigured else { return }
        isConfigured = true

        let container = PersistenceController.shared.container
        let store = TrackStore(context: container.mainContext)
        store.seedSampleTracksIfNeeded()
        self.trackStore = store

        let coordinator = RecordingCoordinator(
            location: LocationService(),
            motion: MotionService(),
            sessionStore: SessionStore(modelContainer: container),
            trackStore: store,
            now: { (wall: Date().timeIntervalSince1970,
                    uptime: ProcessInfo.processInfo.systemUptime) }
        )
        coordinator.delegate = self
        self.coordinator = coordinator
    }

    // MARK: - Track catalogue

    func loadTracks() {
        ensureConfigured()
        availableTracks = trackStore?.allTracks() ?? []
    }

    // MARK: - Permissions

    func requestLocationPermission() {
        ensureConfigured()
        coordinator?.requestLocationPermission()
    }

    // MARK: - Session lifecycle

    func startSession(for track: TrackModel) {
        guard !isRecording else {
            errorMessage = "A session is already in progress"
            return
        }
        ensureConfigured()
        selectedTrack = track
        resetLiveState()
        errorMessage = nil
        coordinator?.start(track: track, userId: FirebaseManager.shared.userId)
        print("[SessionVM] Start requested for \(track.name)")
    }

    func stopSession() {
        Task {
            await coordinator?.stop()
            fetchAllSessions()
            print("[SessionVM] Stop finalized")
        }
    }

    func saveSession() async {
        // Stop finalizes the partial lap, flushes the writer, and persists the
        // session row via SessionStore. Empty-lap sessions are still saved (spec §11).
        await coordinator?.stop()
        fetchAllSessions()
        errorMessage = nil
        print("[SessionVM] Session finalized & saved")
    }

    func cancelSession() {
        Task {
            await coordinator?.cancel()
            resetLiveState()
            isRecording = false
            errorMessage = nil
            print("[SessionVM] Session cancelled")
        }
    }

    // MARK: - Query API

    func fetchAllSessions() {
        let uid = FirebaseManager.shared.userId
        var descriptor = FetchDescriptor<LapSession>(
            sortBy: [SortDescriptor(\.date, order: .reverse)]
        )
        if uid != nil {
            descriptor.predicate = #Predicate<LapSession> { $0.userId == uid }
        }
        do {
            allSessions = try mainContext.fetch(descriptor)
            print("[SessionVM] Fetched \(allSessions.count) sessions for user \(uid ?? "guest")")
        } catch {
            errorMessage = "Failed to fetch: \(error.localizedDescription)"
        }
    }

    func getBestOverallLapTime() -> Double? {
        allSessions.compactMap { $0.bestLapTime > 0 ? $0.bestLapTime : nil }.min()
    }

    func deleteSession(_ session: LapSession) {
        let context = mainContext
        context.delete(session)
        do {
            try context.save()
            allSessions.removeAll { $0.id == session.id }
            errorMessage = nil
            print("[SessionVM] Deleted: \(session.trackName)")
        } catch {
            errorMessage = "Failed to delete: \(error.localizedDescription)"
        }
    }

    func clearError() {
        errorMessage = nil
    }

    // MARK: - Helpers

    private func resetLiveState() {
        currentSession = nil
        currentLapTime = 0.0
        bestLapTime = 0.0
        lastLapTime = 0.0
        totalLaps = 0
        lapCoordinates = []
        currentSpeed = 0.0
        currentLocation = nil
    }
}

// MARK: - RecordingCoordinatorDelegate (mirror coordinator → published state)

extension SessionViewModel {
    func recordingLiveDidUpdate(lapTime: TimeInterval,
                                speed: Double,
                                location: CLLocation?,
                                coordinates: [CLLocationCoordinate2D]) {
        currentLapTime = lapTime
        currentSpeed = speed
        currentLocation = location
        lapCoordinates = coordinates
    }

    func recordingDidCompleteLap(number: Int,
                                 lapTime: TimeInterval,
                                 best: TimeInterval,
                                 last: TimeInterval,
                                 total: Int) {
        totalLaps = total
        bestLapTime = best
        lastLapTime = last
        print("[SessionVM] Lap \(number) complete: \(lapTime) (best \(best))")
    }

    func recordingStateDidChange(isRecording: Bool) {
        self.isRecording = isRecording
    }

    func recordingDidError(_ message: String) {
        errorMessage = message
    }
}

// MARK: - TrackModel display helpers (UI convenience over the seeded legacy point)

extension TrackModel {
    /// Map-center coordinate derived from the seeded legacy start point (0,0 if unseeded).
    var displayCoordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: legacyStartLat ?? 0, longitude: legacyStartLon ?? 0)
    }

    /// Legacy start point as a CLLocation, or nil if the track has no seeded point.
    var displayLocation: CLLocation? {
        guard let lat = legacyStartLat, let lon = legacyStartLon else { return nil }
        return CLLocation(latitude: lat, longitude: lon)
    }
}
```

**3b.** Delete the dead service:
```bash
git rm lapCoachAi/Services/GPSService.swift
```

**3c.** Retype `lapCoachAi/Views/RecordSessionView.swift` to the `TrackModel` surface (the only view still bound to it). Apply these exact replacements:

Replace (map preview center + annotation, both occurrences of `track.startCoordinate` in the selected-track block):
```swift
                            Map(coordinateRegion: .constant(MKCoordinateRegion(
                                center: track.startCoordinate,
                                span: MKCoordinateSpan(latitudeDelta: 0.05, longitudeDelta: 0.05)
                            )), annotationItems: [track]) { track in
                                MapAnnotation(coordinate: track.startCoordinate) {
```
with:
```swift
                            Map(coordinateRegion: .constant(MKCoordinateRegion(
                                center: track.displayCoordinate,
                                span: MKCoordinateSpan(latitudeDelta: 0.05, longitudeDelta: 0.05)
                            )), annotationItems: [track]) { track in
                                MapAnnotation(coordinate: track.displayCoordinate) {
```

Replace (radius caption in the selected-track info card):
```swift
                                HStack {
                                    Label("Finish Line", systemImage: "flag.checkered")
                                    Text("±\(Int(track.finishLineRadius))m radius")
                                }
```
with:
```swift
                                HStack {
                                    Label("Finish Line", systemImage: "flag.checkered")
                                    Text("Start / finish gate")
                                }
```

Replace (sheet local selection state):
```swift
    @State private var selectedTrack: Track?
```
with:
```swift
    @State private var selectedTrack: TrackModel?
```

Replace (sheet picker source):
```swift
                        ForEach(Track.sampleTracks) { track in
```
with:
```swift
                        ForEach(sessionViewModel.availableTracks) { track in
```

Replace (sheet load hook — insert `.task`):
```swift
            .navigationTitle("Select Track")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
```
with:
```swift
            .navigationTitle("Select Track")
            .navigationBarTitleDisplayMode(.inline)
            .task { sessionViewModel.loadTracks() }
            .toolbar {
```

Replace (row view type + caption) — the whole `TrackRowView` struct:
```swift
struct TrackRowView: View {
    let track: Track
    let isSelected: Bool
    
    var body: some View {
        HStack {
            Image(systemName: "flag.checkered")
                .font(.title2)
                .foregroundColor(isSelected ? .red : .gray)
                .frame(width: 40)
            
            VStack(alignment: .leading, spacing: 4) {
                Text(track.name)
                    .font(.headline)
                    .foregroundColor(.white)
                
                Text("Finish radius: \(Int(track.finishLineRadius))m")
                    .font(.caption)
                    .foregroundColor(.gray)
            }
            
            Spacer()
            
            if isSelected {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundColor(.green)
                    .font(.title2)
            }
        }
        .padding()
        .background(isSelected ? Color.red.opacity(0.2) : Color.gray.opacity(0.2))
        .cornerRadius(12)
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(isSelected ? Color.red : Color.clear, lineWidth: 2)
        )
    }
}
```
with:
```swift
struct TrackRowView: View {
    let track: TrackModel
    let isSelected: Bool
    
    var body: some View {
        HStack {
            Image(systemName: "flag.checkered")
                .font(.title2)
                .foregroundColor(isSelected ? .red : .gray)
                .frame(width: 40)
            
            VStack(alignment: .leading, spacing: 4) {
                Text(track.name)
                    .font(.headline)
                    .foregroundColor(.white)
                
                Text("Start / finish gate")
                    .font(.caption)
                    .foregroundColor(.gray)
            }
            
            Spacer()
            
            if isSelected {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundColor(.green)
                    .font(.title2)
            }
        }
        .padding()
        .background(isSelected ? Color.red.opacity(0.2) : Color.gray.opacity(0.2))
        .cornerRadius(12)
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(isSelected ? Color.red : Color.clear, lineWidth: 2)
        )
    }
}
```

Replace (mini-map start marker — flatten the double optional from the new `displayLocation`):
```swift
                            startLocation: sessionViewModel.selectedTrack?.startLocation
```
with:
```swift
                            startLocation: sessionViewModel.selectedTrack.flatMap { $0.displayLocation }
```

Replace (HUD `onAppear` region recenter):
```swift
        .onAppear {
            if let track = sessionViewModel.selectedTrack {
                region.center = track.startCoordinate
            }
        }
```
with:
```swift
        .onAppear {
            if let track = sessionViewModel.selectedTrack {
                region.center = track.displayCoordinate
            }
        }
```

(The START button already calls `sessionViewModel.startSession(for: track)` with `track = sessionViewModel.selectedTrack` — now a `TrackModel` — so it needs no change; and the bottom `#Preview` `.environmentObject(SessionViewModel())` still resolves against the parameterless init.)

- [ ] **Step 4: Run test to verify it passes**
Run: `xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/SessionViewModelTests`
Expected: PASS — all four `@Test`s green (delegate callbacks mirror into `totalLaps`/`bestLapTime`/`lastLapTime`, live update mirrors and `deltaVsBest` computes, state/error mirror, delta is 0 without a best).

- [ ] **Step 5: Build the whole app to confirm the retyped views compile**
Run: `xcodebuild build -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17'`
Expected: BUILD SUCCEEDED — verifies `RecordSessionView.swift` compiles against `selectedTrack: TrackModel?` / `startSession(for: TrackModel)` / `availableTracks`, `GPSService.swift` is gone with no dangling references, and `HomeView`/`LeaderboardView` (which bind only to the unchanged `LapSession` `@Query` surface) are unaffected.

- [ ] **Step 6: Commit**
```bash
git add lapCoachAi/ViewModels/SessionViewModel.swift lapCoachAi/Views/RecordSessionView.swift lapCoachAiTests/SessionViewModelTests.swift && \
git rm lapCoachAi/Services/GPSService.swift && \
git commit -m "feat(recording): SessionViewModel becomes RecordingCoordinator facade; remove legacy GPS/mock code"
```


### Task 15: View updates + dead-code cleanup

**Files:**
- Create: `lapCoachAi/Views/Components/StatCard.swift` (the `StatCard` struct moved verbatim out of `LiveRecordingView.swift` so `HomeView` keeps compiling)
- Create: `lapCoachAi/Views/Components/RecordingUIHelpers.swift` (pure helpers: `shouldDimLiveMap(for:)`, `displayCoordinate(for:)`)
- Delete: `lapCoachAi/Views/LiveRecordingView.swift` (orphaned modern MapKit view, never navigated to)
- Modify: `lapCoachAi/Views/RecordSessionView.swift` (picker switches from `Track.sampleTracks` to `TrackStore.allTracks()`/`TrackModel`; `TrackRowView`/`TrackSelectionSheet`/preview move to `TrackModel`; `LiveTelemetryView` gains `UIApplication.isIdleTimerDisabled` toggling and a `ProcessInfo.thermalState` observer that dims the live map)
- Modify: `lapCoachAi/Models/LapData.swift` (delete the `Track` struct and `Track.sampleTracks` extension once no references remain)
- Test: `lapCoachAiTests/RecordingUIHelpersTests.swift`

**Interfaces:**
- Consumes (from earlier tasks):
  - `@MainActor final class TrackStore { init(context: ModelContext); func seedSampleTracksIfNeeded(); func allTracks() -> [TrackModel] }` (Task 8)
  - `TrackModel` with `var name: String`, `var legacyStartLat: Double?`, `var legacyStartLon: Double?`, `var id: UUID`, and an init `TrackModel(id:name:createdAt:userId:legacyStartLat:legacyStartLon:)` with defaults (Task 2)
  - `SessionViewModel` telemetry surface (unchanged names, still bound by the views): `selectedTrack: TrackModel?`, `startSession(for track: TrackModel)`, `requestLocationPermission()`, `stopSession()`, `saveSession() async`, `isRecording`, `currentLapTime`, `currentSpeed`, `deltaVsBest`, `totalLaps`, `bestLapTime`, `lastLapTime`, `lapCoordinates`, `currentLocation`. This task assumes the coordinator-adapter task already flipped `selectedTrack`/`startSession(for:)` from `Track` to `TrackModel`; verify that before Step 6 (if `selectedTrack` is still `Track?`, this task is out of order).
- Produces (terminal view/cleanup task — no later task depends on it):
  - `StatCard` relocated to `lapCoachAi/Views/Components/StatCard.swift` (same signature `StatCard(title:value:icon:color:)`, still used by `HomeView`)
  - `func shouldDimLiveMap(for state: ProcessInfo.ThermalState) -> Bool`
  - `func displayCoordinate(for track: TrackModel) -> CLLocationCoordinate2D?`

- [ ] **Step 1: Write the failing test**

Create `lapCoachAiTests/RecordingUIHelpersTests.swift`:

```swift
// RecordingUIHelpersTests.swift
// LapCoachAI - Unit tests for the pure live-recording UI helpers
// (thermal-based map dimming + track display coordinate derivation).

import Testing
import Foundation
import CoreLocation
@testable import lapCoachAi

@Suite struct RecordingUIHelpersTests {

    @Test func dimsLiveMapAtSeriousAndCritical() {
        #expect(shouldDimLiveMap(for: .serious) == true)
        #expect(shouldDimLiveMap(for: .critical) == true)
    }

    @Test func keepsLiveMapAtNominalAndFair() {
        #expect(shouldDimLiveMap(for: .nominal) == false)
        #expect(shouldDimLiveMap(for: .fair) == false)
    }

    @MainActor
    @Test func displayCoordinateUsesLegacyStartPoint() throws {
        let track = TrackModel(name: "ProKart Karachi",
                               legacyStartLat: 24.926100,
                               legacyStartLon: 67.092800)
        let coordinate = try #require(displayCoordinate(for: track))
        #expect(abs(coordinate.latitude - 24.926100) < 1e-9)
        #expect(abs(coordinate.longitude - 67.092800) < 1e-9)
    }

    @MainActor
    @Test func displayCoordinateIsNilWithoutLegacyStartPoint() {
        let track = TrackModel(name: "Uncalibrated",
                               legacyStartLat: nil,
                               legacyStartLon: nil)
        #expect(displayCoordinate(for: track) == nil)
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/RecordingUIHelpersTests`
Expected: FAIL — test target fails to compile: `cannot find 'shouldDimLiveMap' in scope` and `cannot find 'displayCoordinate' in scope` (the helpers do not exist yet).

- [ ] **Step 3: Write minimal implementation**

> **Note:** If you already performed this move + `LiveRecordingView.swift` deletion as the blocking first step of Task 14 (its precondition requires it), this step is a no-op verification — confirm the files are as below and skip to Step 4.

Create `lapCoachAi/Views/Components/StatCard.swift` (moved verbatim out of `LiveRecordingView.swift`):

```swift
// StatCard.swift
// LapCoachAI - Reusable stat tile.
// Moved out of LiveRecordingView.swift so HomeView keeps compiling after that
// orphaned view is deleted.

import SwiftUI

struct StatCard: View {
    let title: String
    let value: String
    let icon: String
    var color: Color = .accentColor

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: icon)
                .font(.title2)
                .foregroundStyle(color)

            Text(value)
                .font(.title2.bold())
                .foregroundStyle(.white)

            Text(title)
                .font(.caption)
                .foregroundStyle(.gray)
        }
        .frame(maxWidth: .infinity)
        .padding()
        .background(Color.white.opacity(0.05))
        .cornerRadius(12)
    }
}
```

Create `lapCoachAi/Views/Components/RecordingUIHelpers.swift`:

```swift
// RecordingUIHelpers.swift
// LapCoachAI - Pure, unit-testable helpers for the live recording screen.

import Foundation
import CoreLocation

/// Whether the live map should be dimmed / stop redrawing to shed GPU load.
/// Per the thermal policy (spec §8): dim at `.serious`, stay dimmed at `.critical`,
/// draw normally at `.nominal` / `.fair`. Recording itself is never shed here.
func shouldDimLiveMap(for state: ProcessInfo.ThermalState) -> Bool {
    switch state {
    case .serious, .critical:
        return true
    case .nominal, .fair:
        return false
    @unknown default:
        return false
    }
}

/// The coordinate used to center a track's preview / start marker in the UI.
/// Derived from the seeded legacy start point (spec §5.1); nil until a track has one.
func displayCoordinate(for track: TrackModel) -> CLLocationCoordinate2D? {
    guard let lat = track.legacyStartLat, let lon = track.legacyStartLon else { return nil }
    return CLLocationCoordinate2D(latitude: lat, longitude: lon)
}
```

Delete the orphaned view (robust whether or not it is tracked):

```bash
git rm -f --ignore-unmatch lapCoachAi/Views/LiveRecordingView.swift
rm -f lapCoachAi/Views/LiveRecordingView.swift
```

- [ ] **Step 4: Run test to verify it passes**

Run: `xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/RecordingUIHelpersTests`
Expected: PASS. The `xcodebuild test` build also compiles the whole app target, proving `HomeView` still resolves `StatCard` (now in `Components/StatCard.swift`) and that deleting `LiveRecordingView.swift` broke nothing.

- [ ] **Step 5: Commit**

```bash
git add lapCoachAi/Views/Components/StatCard.swift \
        lapCoachAi/Views/Components/RecordingUIHelpers.swift \
        lapCoachAiTests/RecordingUIHelpersTests.swift
git commit -m "feat(recording): move StatCard to Components, add live-recording UI helpers, delete orphaned LiveRecordingView"
```

- [ ] **Step 6: Write minimal implementation (migrate RecordSessionView to TrackModel + idle timer + thermal dimming)**

First verify the ViewModel surface is already `TrackModel` (else this task is out of order):

```bash
grep -n "var selectedTrack\|func startSession" lapCoachAi/ViewModels/SessionViewModel.swift
```
Expected: `var selectedTrack: TrackModel?` and `func startSession(for track: TrackModel)`.

Replace the entire contents of `lapCoachAi/Views/RecordSessionView.swift` with:

```swift
// RecordSessionView.swift
// LapCoachAI - GPS session recording with track selection (recording foundation)

import SwiftUI
import MapKit
import CoreLocation
import Combine
import UIKit
import SwiftData

struct RecordSessionView: View {
    @EnvironmentObject private var sessionViewModel: SessionViewModel

    @State private var showTrackSelection = false
    @State private var navigateToTelemetry = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            VStack(spacing: 32) {
                // Header
                VStack(spacing: 8) {
                    Image(systemName: "record.circle")
                        .font(.system(size: 60))
                        .foregroundColor(.red)

                    Text("Record Session")
                        .font(.title.bold())
                        .foregroundColor(.white)

                    Text("GPS lap timing with real-time telemetry")
                        .font(.subheadline)
                        .foregroundColor(.gray)
                }
                .padding(.top, 20)

                // Track Selection Section
                VStack(spacing: 16) {
                    if let track = sessionViewModel.selectedTrack {
                        // Show selected track with map preview
                        VStack(spacing: 12) {
                            Text("Selected Track")
                                .font(.caption)
                                .foregroundColor(.gray)

                            // Mini map preview
                            Map(coordinateRegion: .constant(MKCoordinateRegion(
                                center: previewCenter(for: track),
                                span: MKCoordinateSpan(latitudeDelta: 0.05, longitudeDelta: 0.05)
                            )), annotationItems: previewMarkers(for: track)) { marker in
                                MapAnnotation(coordinate: marker.coordinate) {
                                    VStack {
                                        Image(systemName: "flag.checkered.2.crossed")
                                            .font(.title2)
                                            .foregroundColor(.red)
                                        Text("START")
                                            .font(.caption2.bold())
                                            .foregroundColor(.white)
                                            .padding(2)
                                            .background(Color.red)
                                            .cornerRadius(3)
                                    }
                                }
                            }
                            .frame(height: 200)
                            .cornerRadius(12)
                            .overlay(
                                RoundedRectangle(cornerRadius: 12)
                                    .stroke(Color.red, lineWidth: 2)
                            )

                            // Track info
                            VStack(spacing: 8) {
                                Text(track.name)
                                    .font(.headline)
                                    .foregroundColor(.white)

                                Label("Start / finish line", systemImage: "flag.checkered")
                                    .font(.caption)
                                    .foregroundColor(.gray)
                            }
                            .padding()
                            .frame(maxWidth: .infinity)
                            .background(Color.gray.opacity(0.2))
                            .cornerRadius(12)

                            // Change track button
                            Button {
                                showTrackSelection = true
                            } label: {
                                Text("Change Track")
                                    .font(.subheadline)
                                    .foregroundColor(.orange)
                            }
                        }
                    } else {
                        // Show track selection button
                        VStack(spacing: 16) {
                            Image(systemName: "map")
                                .font(.system(size: 50))
                                .foregroundColor(.gray)

                            Text("No track selected")
                                .font(.headline)
                                .foregroundColor(.gray)

                            Button {
                                showTrackSelection = true
                            } label: {
                                HStack {
                                    Image(systemName: "map.fill")
                                    Text("Select Track")
                                        .fontWeight(.bold)
                                }
                                .frame(maxWidth: .infinity)
                                .padding()
                                .background(Color.orange)
                                .foregroundColor(.white)
                                .cornerRadius(12)
                            }
                        }
                        .padding()
                        .frame(maxWidth: .infinity)
                        .background(Color.gray.opacity(0.2))
                        .cornerRadius(12)
                    }
                }
                .padding(.horizontal)

                Spacer()

                // Start Recording Button
                if sessionViewModel.selectedTrack != nil {
                    VStack(spacing: 16) {
                        Text("Ready to start GPS recording")
                            .font(.caption)
                            .foregroundColor(.gray)

                        NavigationLink(destination: LiveTelemetryView(), isActive: $navigateToTelemetry) {
                            EmptyView()
                        }
                        .hidden()

                        Button {
                            sessionViewModel.requestLocationPermission()
                            navigateToTelemetry = true
                        } label: {
                            HStack {
                                Image(systemName: "play.circle.fill")
                                    .font(.title)
                                Text("Start Recording")
                                    .font(.title3.bold())
                            }
                            .frame(maxWidth: .infinity)
                            .padding()
                            .background(
                                LinearGradient(
                                    colors: [.green, .green.opacity(0.8)],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                            )
                            .foregroundColor(.white)
                            .cornerRadius(12)
                            .shadow(color: .green.opacity(0.5), radius: 10)
                        }

                        Text("GPS accuracy is best outdoors with clear sky")
                            .font(.caption2)
                            .foregroundColor(.gray)
                            .multilineTextAlignment(.center)
                    }
                    .padding(.horizontal)
                }

                Spacer()
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showTrackSelection) {
            TrackSelectionSheet()
        }
    }

    // MARK: - Preview helpers (TrackModel-based)

    private func previewCenter(for track: TrackModel) -> CLLocationCoordinate2D {
        displayCoordinate(for: track) ?? CLLocationCoordinate2D(latitude: 0, longitude: 0)
    }

    private func previewMarkers(for track: TrackModel) -> [MapAnnotationItem] {
        guard let coordinate = displayCoordinate(for: track) else { return [] }
        return [MapAnnotationItem(id: "start", coordinate: coordinate, color: .red)]
    }
}

// MARK: - Track Selection Sheet (Inline)
struct TrackSelectionSheet: View {
    @EnvironmentObject private var sessionViewModel: SessionViewModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    @State private var selectedTrack: TrackModel?
    @State private var tracks: [TrackModel] = []

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()

                ScrollView {
                    VStack(spacing: 16) {
                        ForEach(tracks, id: \.id) { track in
                            TrackRowView(
                                track: track,
                                isSelected: selectedTrack?.id == track.id
                            )
                            .onTapGesture {
                                selectedTrack = track
                            }
                        }
                    }
                    .padding()
                }
            }
            .navigationTitle("Select Track")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        dismiss()
                    }
                }

                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        sessionViewModel.selectedTrack = selectedTrack
                        dismiss()
                    }
                    .disabled(selectedTrack == nil)
                }
            }
            .onAppear(perform: loadTracks)
        }
    }

    private func loadTracks() {
        let store = TrackStore(context: modelContext)
        store.seedSampleTracksIfNeeded()
        tracks = store.allTracks()
    }
}

struct TrackRowView: View {
    let track: TrackModel
    let isSelected: Bool

    var body: some View {
        HStack {
            Image(systemName: "flag.checkered")
                .font(.title2)
                .foregroundColor(isSelected ? .red : .gray)
                .frame(width: 40)

            VStack(alignment: .leading, spacing: 4) {
                Text(track.name)
                    .font(.headline)
                    .foregroundColor(.white)

                Text("Start / finish line")
                    .font(.caption)
                    .foregroundColor(.gray)
            }

            Spacer()

            if isSelected {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundColor(.green)
                    .font(.title2)
            }
        }
        .padding()
        .background(isSelected ? Color.red.opacity(0.2) : Color.gray.opacity(0.2))
        .cornerRadius(12)
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(isSelected ? Color.red : Color.clear, lineWidth: 2)
        )
    }
}

// MARK: - Live Telemetry View (Landscape Racing HUD)
struct LiveTelemetryView: View {
    @EnvironmentObject private var sessionViewModel: SessionViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var showSaveAlert = false
    @State private var dimLiveMap = false
    @State private var region = MKCoordinateRegion(
        center: CLLocationCoordinate2D(latitude: 37.3352, longitude: -122.0096),
        span: MKCoordinateSpan(latitudeDelta: 0.01, longitudeDelta: 0.01)
    )

    var deltaColor: Color {
        if sessionViewModel.bestLapTime == 0 { return .white }
        return sessionViewModel.deltaVsBest < 0 ? .green : .red
    }

    var deltaText: String {
        if sessionViewModel.bestLapTime == 0 { return "--:--" }
        let delta = sessionViewModel.deltaVsBest
        let prefix = delta >= 0 ? "+" : ""
        return prefix + abs(delta).formattedTime()
    }

    private var liveStartLocation: CLLocation? {
        guard let track = sessionViewModel.selectedTrack,
              let coordinate = displayCoordinate(for: track) else { return nil }
        return CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            GeometryReader { geometry in
                HStack(spacing: 0) {
                    // Main telemetry (70%)
                    VStack(spacing: 20) {
                        // Current Lap Time (HUGE)
                        VStack(spacing: 4) {
                            Text("CURRENT LAP")
                                .font(.caption)
                                .foregroundColor(.gray)

                            Text(sessionViewModel.currentLapTime.formattedTime())
                                .font(.system(size: 80, weight: .bold, design: .monospaced))
                                .foregroundColor(.white)
                        }
                        .padding(.top, 20)

                        // Delta & Speed
                        HStack(spacing: 16) {
                            VStack {
                                Text("DELTA")
                                    .font(.caption)
                                    .foregroundColor(.gray)

                                Text(deltaText)
                                    .font(.system(size: 32, weight: .bold, design: .monospaced))
                                    .foregroundColor(deltaColor)
                                    .animation(.easeInOut(duration: 0.3), value: sessionViewModel.deltaVsBest)
                            }

                            Rectangle()
                                .fill(Color.gray.opacity(0.3))
                                .frame(width: 2, height: 40)

                            VStack {
                                Text("SPEED")
                                    .font(.caption)
                                    .foregroundColor(.gray)

                                Text(sessionViewModel.currentSpeed.formattedSpeedKmh())
                                    .font(.system(size: 32, weight: .bold, design: .monospaced))
                                    .foregroundColor(.cyan)
                            }
                        }

                        // Lap Stats
                        HStack(spacing: 40) {
                            StatBox(
                                label: "LAP",
                                value: "\(sessionViewModel.totalLaps)",
                                color: .purple
                            )

                            StatBox(
                                label: "BEST LAP",
                                value: sessionViewModel.bestLapTime > 0 ? sessionViewModel.bestLapTime.formattedTime() : "--:--",
                                color: .green
                            )

                            StatBox(
                                label: "LAST LAP",
                                value: sessionViewModel.lastLapTime > 0 ? sessionViewModel.lastLapTime.formattedTime() : "--:--",
                                color: .orange
                            )
                        }

                        Spacer()

                        // Control Buttons
                        HStack(spacing: 20) {
                            if !sessionViewModel.isRecording {
                                Button {
                                    if let track = sessionViewModel.selectedTrack {
                                        sessionViewModel.startSession(for: track)
                                    }
                                } label: {
                                    HStack {
                                        Image(systemName: "play.fill")
                                        Text("START")
                                            .fontWeight(.bold)
                                    }
                                    .frame(width: 140, height: 50)
                                    .background(Color.green)
                                    .foregroundColor(.black)
                                    .cornerRadius(10)
                                }
                            } else {
                                Button {
                                    sessionViewModel.stopSession()
                                } label: {
                                    HStack {
                                        Image(systemName: "stop.fill")
                                        Text("STOP")
                                            .fontWeight(.bold)
                                    }
                                    .frame(width: 140, height: 50)
                                    .background(Color.red)
                                    .foregroundColor(.white)
                                    .cornerRadius(10)
                                }

                                Button {
                                    showSaveAlert = true
                                } label: {
                                    HStack {
                                        Image(systemName: "square.and.arrow.down")
                                        Text("SAVE")
                                            .fontWeight(.bold)
                                    }
                                    .frame(width: 140, height: 50)
                                    .background(Color.blue)
                                    .foregroundColor(.white)
                                    .cornerRadius(10)
                                }
                                .disabled(sessionViewModel.totalLaps == 0)
                                .opacity(sessionViewModel.totalLaps == 0 ? 0.5 : 1.0)
                            }
                        }
                        .padding(.bottom, 20)
                    }
                    .frame(width: geometry.size.width * 0.7)

                    // Mini Map (30%)
                    VStack(spacing: 8) {
                        Text("GPS TRACE")
                            .font(.caption2)
                            .foregroundColor(.gray)

                        MapView(
                            region: $region,
                            coordinates: sessionViewModel.lapCoordinates,
                            currentLocation: sessionViewModel.currentLocation,
                            startLocation: liveStartLocation
                        )
                        .cornerRadius(12)
                        .padding(8)
                        .opacity(dimLiveMap ? 0.3 : 1.0)
                        .overlay(alignment: .bottom) {
                            if dimLiveMap {
                                Text("Map dimmed — device hot")
                                    .font(.caption2)
                                    .foregroundColor(.orange)
                                    .padding(6)
                            }
                        }
                    }
                    .frame(width: geometry.size.width * 0.3)
                    .background(Color.gray.opacity(0.2))
                }
            }
        }
        .navigationBarHidden(true)
        .statusBar(hidden: true)
        .alert("Save Session?", isPresented: $showSaveAlert) {
            Button("Cancel", role: .cancel) { }
            Button("Save") {
                Task {
                    await sessionViewModel.saveSession()
                    dismiss()
                }
            }
        } message: {
            Text("Save this session with \(sessionViewModel.totalLaps) laps?")
        }
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
            dimLiveMap = shouldDimLiveMap(for: ProcessInfo.processInfo.thermalState)
            if let track = sessionViewModel.selectedTrack,
               let coordinate = displayCoordinate(for: track) {
                region.center = coordinate
            }
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
        }
        .onReceive(NotificationCenter.default.publisher(for: ProcessInfo.thermalStateDidChangeNotification)) { _ in
            dimLiveMap = shouldDimLiveMap(for: ProcessInfo.processInfo.thermalState)
        }
        .onChange(of: sessionViewModel.currentLocation) { _, newLocation in
            guard !dimLiveMap, let location = newLocation else { return }
            region.center = location.coordinate
        }
    }
}

// MARK: - Stat Box Component
struct StatBox: View {
    let label: String
    let value: String
    let color: Color

    var body: some View {
        VStack(spacing: 4) {
            Text(label)
                .font(.caption2)
                .foregroundColor(.gray)

            Text(value)
                .font(.system(size: 20, weight: .bold, design: .monospaced))
                .foregroundColor(color)
        }
        .frame(width: 120)
        .padding(.vertical, 12)
        .background(Color.gray.opacity(0.2))
        .cornerRadius(8)
    }
}

// MARK: - Map View Component
struct MapView: View {
    @Binding var region: MKCoordinateRegion
    let coordinates: [CLLocationCoordinate2D]
    let currentLocation: CLLocation?
    let startLocation: CLLocation?

    var body: some View {
        Map(coordinateRegion: $region, annotationItems: mapAnnotations()) { item in
            MapAnnotation(coordinate: item.coordinate) {
                Circle()
                    .fill(item.color)
                    .frame(width: 12, height: 12)
                    .overlay(
                        Circle()
                            .stroke(Color.white, lineWidth: 2)
                    )
            }
        }
    }

    private func mapAnnotations() -> [MapAnnotationItem] {
        var items: [MapAnnotationItem] = []

        if let start = startLocation {
            items.append(MapAnnotationItem(
                id: "start",
                coordinate: start.coordinate,
                color: .green
            ))
        }

        if let current = currentLocation {
            items.append(MapAnnotationItem(
                id: "current",
                coordinate: current.coordinate,
                color: .red
            ))
        }

        return items
    }
}

struct MapAnnotationItem: Identifiable {
    let id: String
    let coordinate: CLLocationCoordinate2D
    let color: Color
}

#Preview {
    NavigationStack {
        RecordSessionView()
            .environmentObject(SessionViewModel())
    }
}
```

- [ ] **Step 7: Build to verify it compiles**

Run: `xcodebuild build -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17'`
Expected: BUILD SUCCEEDED. This is the "test" for the pure-view wiring: the whole app compiles with the `TrackModel`-based picker, `TrackStore.allTracks()`, idle-timer toggling, and the thermal observer. (Pre-existing `Map(coordinateRegion:)` / `MapAnnotation` / `NavigationLink(isActive:)` deprecation warnings are unchanged and non-fatal.)

- [ ] **Step 8: Commit**

```bash
git add lapCoachAi/Views/RecordSessionView.swift
git commit -m "feat(recording): drive track picker from TrackStore/TrackModel, keep screen awake, dim live map when thermally stressed"
```

- [ ] **Step 9: Write minimal implementation (delete the dead Track struct)**

Confirm no references to the legacy `Track` value type remain before deleting it:

```bash
grep -rn "Track\.\|sampleTracks\|finishLineRadius\|startCoordinate\|\.startLocation\|: Track\b\|Track?\|\[Track\]\|Track(" lapCoachAi --include="*.swift" \
  | grep -v "TrackModel\|TrackStore\|TrackGate\|TrackSelection\|TrackRow"
```
Expected: matches **only** inside `lapCoachAi/Models/LapData.swift` (the `Track` struct + `sampleTracks` block below). If any match appears in `SessionViewModel.swift`, `RecordSessionView.swift`, or elsewhere, stop — an earlier task's migration is incomplete and must be finished first.

Then edit `lapCoachAi/Models/LapData.swift` and remove this entire block (from the MARK comment through the closing brace of the extension), leaving the `LapData` `@Model` above it untouched:

```swift
// MARK: - Track Model for GPS Lap Timing (Phase 1B)

struct Track: Identifiable, Codable, Hashable {
    let id: UUID
    let name: String
    let startLatitude: Double
    let startLongitude: Double
    let finishLineRadius: Double
    
    init(id: UUID = UUID(), name: String, startLatitude: Double, startLongitude: Double, finishLineRadius: Double = 10.0) {
        self.id = id
        self.name = name
        self.startLatitude = startLatitude
        self.startLongitude = startLongitude
        self.finishLineRadius = finishLineRadius
    }
    
    var startCoordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: startLatitude, longitude: startLongitude)
    }
    
    var startLocation: CLLocation {
        CLLocation(latitude: startLatitude, longitude: startLongitude)
    }
}

extension Track {
    static let sampleTracks: [Track] = [
        Track(name: "ProKart Karachi", startLatitude: 24.926100, startLongitude: 67.092800, finishLineRadius: 15.0),
        Track(name: "Dubai Kartdrome", startLatitude: 25.050200, startLongitude: 55.241600, finishLineRadius: 12.0),
        Track(name: "Bahrain Karting Circuit", startLatitude: 26.032500, startLongitude: 50.510600, finishLineRadius: 15.0),
        Track(name: "Test Track (Current Location)", startLatitude: 37.3352, startLongitude: -122.0096, finishLineRadius: 10.0)
    ]
}
```

(The `import CoreLocation` at the top of `LapData.swift` may now be unused — leave it; it only produces a harmless warning and Task 2's additions do not depend on it.)

- [ ] **Step 10: Build to verify it passes, then commit**

Run: `xcodebuild build -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17'`
Expected: BUILD SUCCEEDED — the `Track` value type is gone and nothing references it.

```bash
git add lapCoachAi/Models/LapData.swift
git commit -m "feat(recording): remove dead Track struct and hardcoded sampleTracks (superseded by TrackModel)"
```

- [ ] **Step 11: Device / UI smoke verification**

The remaining behavior is UI-only (no simulator assertion). Run this manual checklist on a real iPhone (GPS is unreliable in the simulator; the thermal dim can be exercised in the simulator via **Xcode ▸ Debug ▸ Simulate Thermal State ▸ Serious**):

Checklist and expected observations:
1. **StatCard move** — Open the Home tab. Quick Stats still shows two `StatCard` tiles ("Sessions", "Best Lap"). Confirms `StatCard` resolves from `Views/Components/StatCard.swift` after `LiveRecordingView.swift` deletion.
2. **Track picker (TrackModel)** — Record tab ▸ "Select Track". The sheet lists the seeded `TrackModel` rows (ProKart Karachi, Dubai Kartdrome, Bahrain Karting Circuit, Test Track). Tap one ▸ "Done". The preview map centers on that track's start point and shows the name with a "Start / finish line" label (no "±Nm radius" text — `finishLineRadius` is gone).
3. **Telemetry surface unchanged** — Start Recording ▸ `LiveTelemetryView`. CURRENT LAP, DELTA, SPEED, LAP, BEST LAP, LAST LAP all populate from the same `sessionViewModel` bindings (`currentLapTime`, `deltaVsBest`, `currentSpeed`, `totalLaps`, `bestLapTime`, `lastLapTime`, `isRecording`) — names verified unchanged.
4. **Idle timer** — On `LiveTelemetryView`, leave the phone untouched past the Auto-Lock interval; the screen must **not** dim or lock. Navigate back; normal Auto-Lock resumes (`isIdleTimerDisabled` reset in `.onDisappear`).
5. **Thermal dim** — With `LiveTelemetryView` visible, set thermal state to **Serious** (Xcode Debug menu, or real heat). The GPS-trace mini map dims to 30% opacity, the "Map dimmed — device hot" note appears, and the map stops recentering on new fixes. Return to **Nominal**; the map returns to full opacity and recenters again.

**Note — every changed reference (deliverable):**

| File | Change |
|---|---|
| `lapCoachAi/Views/LiveRecordingView.swift` | **Deleted.** Contained `StatCard` (moved) and the orphaned `LiveRecordingView` (never navigated to); its `selectedTrack`/`startCoordinate` reads (old lines 96, 194–195, 349) removed with the file. |
| `lapCoachAi/Views/Components/StatCard.swift` | **New.** `StatCard` moved verbatim; still consumed by `HomeView.swift` (lines 55, 62). |
| `lapCoachAi/Views/Components/RecordingUIHelpers.swift` | **New.** `shouldDimLiveMap(for:)`, `displayCoordinate(for:)`. |
| `lapCoachAi/Views/RecordSessionView.swift` | Imports += `CoreLocation`, `Combine`, `UIKit`, `SwiftData`. `TrackSelectionSheet`: `selectedTrack` `Track?`→`TrackModel?`, `ForEach(Track.sampleTracks)`→`ForEach(tracks, id: \.id)` sourced from `TrackStore(context:).seedSampleTracksIfNeeded()`+`allTracks()`. `TrackRowView.track` `Track`→`TrackModel`; `finishLineRadius` subtitle→"Start / finish line". `RecordSessionView` preview: `track.startCoordinate`→`previewCenter(for:)`/`displayCoordinate`, `track.finishLineRadius` label removed, `annotationItems: [track]`→`previewMarkers(for:)` (`[MapAnnotationItem]`). `LiveTelemetryView`: `selectedTrack?.startLocation`→`liveStartLocation` (via `displayCoordinate`), region center via `displayCoordinate`, added `isIdleTimerDisabled` on `.onAppear`/`.onDisappear`, added `thermalStateDidChangeNotification` observer + `dimLiveMap` opacity/overlay, `.onChange` skips recentering while dimmed. |
| `lapCoachAi/Models/LapData.swift` | Removed the `Track` struct + `Track.sampleTracks` extension (superseded by `TrackModel`/`TrackStore`). `LapData` `@Model` unchanged. |
| `lapCoachAiTests/RecordingUIHelpersTests.swift` | **New.** Tests for `shouldDimLiveMap` and `displayCoordinate`. |
| `lapCoachAi/ViewModels/SessionViewModel.swift` | **Not modified here.** Relies on the earlier coordinator-adapter task having flipped `selectedTrack: TrackModel?` and `startSession(for: TrackModel)`; verified in Step 6. |



### Task 16: Hardening — spec §8/§11 completeness and launch wiring

This task closes the spec §8 (background/thermal/recovery) and §11 (error-handling) gaps left by Tasks 4/9/11/12/13/14/15 and wires crash recovery into app launch. It edits files created in earlier tasks, so run it last. Each concern is its own test-or-build + commit cycle.

**Files:**
- Modify: `lapCoachAi/Services/SessionStore.swift` (add `deleteSession(id:)`)
- Modify: `lapCoachAi/Recording/RecordingCoordinator.swift` (thermal max, background/foreground events, permission guard, disk-full stop, `@Sendable` `now`, wire `cancel()` to delete the row)
- Modify: `lapCoachAi/Telemetry/TelemetryWriter.swift` (latch the first write error, surface it from `flush()`)
- Modify: `lapCoachAi/Recording/LocationService.swift` (drop fixes older than 1.5 s before emitting)
- Modify: `lapCoachAi/Views/RecordSessionView.swift` (denied-permission state with a Settings link; `.critical` thermal warning banner)
- Modify: `lapCoachAi/lapCoachAiApp.swift` (run `SessionRecoveryService.recover()` once on launch)
- Test: `lapCoachAiTests/SessionStoreDeleteTests.swift`, `lapCoachAiTests/CoordinatorHardeningTests.swift`

**Interfaces:**
- Consumes: `SessionStore` (Task 11), `RecordingCoordinator` + `RecordingCoordinatorDelegate` (Task 12), `SessionRecoveryService.recover()` + `init(sessionStore:trackStore:telemetryDirectory:)` (Task 13), `TelemetryWriter.flush()` (Task 4), `TelemetryEvent`/`TelemetryEventKind` (Task 3), `SessionStore.telemetryDirectory()` (Task 11), `TrackStore(context:)` (Task 8), `PersistenceController.shared.container` (Task 2).
- Produces: `SessionStore.deleteSession(id: UUID) throws` (an intentional addition to the frozen SessionStore surface — the only new cross-task symbol); a `RecoveryRunner` marker on the app root that runs recovery exactly once.

- [ ] **Step 1: Failing test — `SessionStore.deleteSession` removes the row and cascades**

Create `lapCoachAiTests/SessionStoreDeleteTests.swift`:
```swift
import Testing
import Foundation
import SwiftData
@testable import lapCoachAi

@Suite("SessionStore.deleteSession")
struct SessionStoreDeleteTests {
    private func makeStore() throws -> (SessionStore, ModelContainer) {
        let schema = Schema([LapSession.self, LapData.self, TrackModel.self, TrackGate.self])
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: schema, configurations: [config])
        return (SessionStore(modelContainer: container), container)
    }

    @Test func deleteRemovesSessionAndLaps() async throws {
        let (store, container) = try makeStore()
        let id = UUID()
        try await store.beginSession(id: id, trackId: nil, trackName: "T", userId: "u",
                                     fileName: "\(id).lct", anchorWallEpoch: 1000, anchorUptime: 10, date: Date())
        try await store.appendLap(sessionId: id, lapNumber: 1, lapTime: 42, startT: 0, endT: 42,
                                  isComplete: true, isOutLap: false, maxSpeed: 30, avgSpeed: 25)
        try await store.deleteSession(id: id)

        let ctx = ModelContext(container)
        #expect(try ctx.fetch(FetchDescriptor<LapSession>()).isEmpty)
        #expect(try ctx.fetch(FetchDescriptor<LapData>()).isEmpty)   // cascade delete
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/SessionStoreDeleteTests/deleteRemovesSessionAndLaps`
Expected: FAIL — `SessionStore` has no `deleteSession(id:)` (compile error).

- [ ] **Step 3: Add `deleteSession` to `SessionStore`**

Add this method inside `SessionStore` (it runs on the actor's `modelContext`; the cascade relationship removes the `LapData` rows):
```swift
    /// Delete a session row (and, by cascade, its laps). Used by RecordingCoordinator.cancel().
    func deleteSession(id: UUID) throws {
        let d = FetchDescriptor<LapSession>(predicate: #Predicate { $0.id == id })
        guard let session = try modelContext.fetch(d).first else { return }
        modelContext.delete(session)
        try modelContext.save()
    }
```

- [ ] **Step 4: Run test to verify it passes**

Run: `xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/SessionStoreDeleteTests/deleteRemovesSessionAndLaps`
Expected: PASS

- [ ] **Step 5: Wire `cancel()` to delete the row, and commit**

In `RecordingCoordinator.cancel()`, after aborting the writer and removing the `.lct` file, delete the row so a cancelled session leaves no ghost in history (fixes the leftover `state == "recording"` row):
```swift
        // after: await writer.abort(); try? FileManager.default.removeItem(at: fileURL)
        try? await sessionStore.deleteSession(id: sessionId)
```
Update the existing `cancelAbortsAndDeletesFile` coordinator test (Task 12) so it now asserts the row is **gone** (`fetch(LapSession).isEmpty`) rather than still `"recording"`.
```bash
git add lapCoachAi/Services/SessionStore.swift lapCoachAi/Recording/RecordingCoordinator.swift lapCoachAiTests/SessionStoreDeleteTests.swift lapCoachAiTests/RecordingCoordinatorTests.swift && git commit -m "feat(recording): cancel() deletes the session row via SessionStore.deleteSession"
```

- [ ] **Step 6: Track the worst thermal state and persist it (spec §5.1/§8)**

In `RecordingCoordinator`, add a running max and feed it from the per-batch quality record (MotionService already reads `ProcessInfo.thermalState` into `quality.thermalState`):
```swift
    private var worstThermalState: Int = 0     // 0 == .nominal
```
In the motion-batch handler, right after receiving `quality`:
```swift
        worstThermalState = max(worstThermalState, Int(quality.thermalState))
```
In `stop()`, pass it to `finalizeSession` instead of the literal `0`:
```swift
        try? await sessionStore.finalizeSession(sessionId: sessionId, totalLaps: totalLaps,
                                                bestLapTime: bestLapTime, worstThermalState: worstThermalState)
```
(Recovery in Task 13 legitimately keeps `0` — thermal history is not observable after a crash.) Verify with a build.

- [ ] **Step 7: Emit background/foreground events (spec §8, event kinds 2/3)**

In `RecordingCoordinator`, observe app-lifecycle notifications while recording so downstream can mask backgrounded windows. Add stored observers, register them in `start()`, remove them in `stop()`/`cancel()`:
```swift
    private var lifecycleObservers: [NSObjectProtocol] = []

    private func startLifecycleObservers() {
        let nc = NotificationCenter.default
        let bg = nc.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            self?.emitLifecycle(.background)
        }
        let fg = nc.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
            self?.emitLifecycle(.foreground)
        }
        lifecycleObservers = [bg, fg]
    }
    private func stopLifecycleObservers() {
        lifecycleObservers.forEach { NotificationCenter.default.removeObserver($0) }
        lifecycleObservers.removeAll()
    }
    private func emitLifecycle(_ kind: TelemetryEventKind) {
        let t = now().uptime - clock.anchorUptime
        enqueueIO { await self.writer.appendEvent(TelemetryEvent(t: t, kind: kind, lapNumber: 0, flags: 0)) }
    }
```
Call `startLifecycleObservers()` in `start()` and `stopLifecycleObservers()` in `stop()` and `cancel()`. `import UIKit` if not already present. Verify with a build.

- [ ] **Step 8: Block recording when location is denied, with a Settings link (spec §11, UC-011)**

In `RecordingCoordinator.start(track:userId:)`, guard before creating the session:
```swift
        let status = location.authorizationStatus
        if status == .denied || status == .restricted {
            delegate?.recordingDidError("Location access is off. LapCoach needs GPS to record a session — turn it on in Settings.")
            return
        }
```
In `RecordSessionView` (the "Start Recording" area), when `sessionViewModel.errorMessage` reflects the denied state, present a button that opens Settings:
```swift
        Button("Open Settings") {
            if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
        }
```
Verify with a build and a manual check (deny location in Settings → Start shows the message + working Settings button).

- [ ] **Step 9: Surface a disk-full / write failure instead of swallowing it (spec §11)**

In `TelemetryWriter`, latch the first write error and throw it from `flush()`:
```swift
    private var firstWriteError: Error?

    // in the private write(_:) path, replace the print-and-continue catch with:
    //   catch { if firstWriteError == nil { firstWriteError = error } }

    func flush() throws {
        if let e = firstWriteError { throw e }
        // ...existing flush body...
    }
```
In `RecordingCoordinator`, replace the periodic `try?`-flush with a real `try` that on failure stops recording while keeping flushed chunks:
```swift
        do { try await writer.flush() }
        catch {
            delegate?.recordingDidError("Recording stopped — could not write telemetry (\(error.localizedDescription)). Your laps so far are saved.")
            await stop()
        }
```
Verify with a build (disk-full is validated on device, not in a unit test — note it in the device checklist).

- [ ] **Step 10: Warn the user at `.critical` thermal (spec §8)**

In `RecordingUIHelpers.swift` add a distinct predicate (dimming already covers `.serious`+`.critical`):
```swift
    /// True only at .critical — surface a visible warning, not just map dimming.
    func shouldWarnUser(for state: ProcessInfo.ThermalState) -> Bool { state == .critical }
```
In `LiveTelemetryView`, when `shouldWarnUser(for:)` is true, overlay a banner ("Phone is overheating — recording continues, but move it out of direct sun"). Add a `@Test` for `shouldWarnUser` (true only for `.critical`) alongside the existing `RecordingUIHelpersTests`.

- [ ] **Step 11: Drop stale GPS fixes at the source (spec §7 age gate)**

In `LocationService`'s `didUpdateLocations`, before building/emitting the `GPSSample`, skip fixes older than 1.5 s (it already computes `fixAge`):
```swift
        let fixAge = Date().timeIntervalSince1970 - loc.timestamp.timeIntervalSince1970
        guard fixAge <= 1.5 else { continue }
```
Verify the pure `makeGPSSample` test still passes and add one asserting a fix with `fixAge > 1.5` is not emitted (feed a `CLLocation` with an old `timestamp`).

- [ ] **Step 12: Mark the `now` closure `@Sendable` (strict concurrency)**

In `RecordingCoordinator`, change the stored property and `init` parameter type from `() -> (wall: Double, uptime: Double)` to `@Sendable () -> (wall: Double, uptime: Double)` (it is captured into a `Task` in the reanchor loop). Update the matching parameter type wherever `SessionViewModel` (Task 14) constructs the coordinator. The supplied closures are non-capturing, so no call site changes. Build to confirm the concurrency warning/error is gone.

- [ ] **Step 13: Run recovery once on launch, and commit**

In `lapCoachAiApp.swift`, run crash recovery + the orphan sweep exactly once when the app appears. Add to the root view in the `WindowGroup`:
```swift
                .task {
                    guard !Self.recoveryRan else { return }
                    Self.recoveryRan = true
                    let container = PersistenceController.shared.container
                    let recovery = SessionRecoveryService(
                        sessionStore: SessionStore(modelContainer: container),
                        trackStore: TrackStore(context: container.mainContext),
                        telemetryDirectory: SessionStore.telemetryDirectory())
                    await recovery.recover()
                }
```
Add `private static var recoveryRan = false` to `lapCoachAiApp` (or use an `@State` flag on the root view) so recovery does not re-run on scene reactivation. This must ship together with the Task 11 `deleteOrphanTelemetry` row-protection fix (already applied there) — otherwise the first launch with completed sessions older than 7 days would delete their blobs.
```bash
git add lapCoachAi/Recording/RecordingCoordinator.swift lapCoachAi/Telemetry/TelemetryWriter.swift lapCoachAi/Recording/LocationService.swift lapCoachAi/Views/RecordSessionView.swift lapCoachAi/Views/Components/RecordingUIHelpers.swift lapCoachAi/lapCoachAiApp.swift lapCoachAiTests/ && git commit -m "feat(recording): thermal max, lifecycle+disk-full events, permission gate, age gate, launch recovery wiring"
```

- [ ] **Step 14: Full suite + device checklist**

Run: `xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17'`
Expected: PASS (whole app builds; all unit suites green).
Device checklist (append to the manual checks from Tasks 9/10/15): (a) deny location → recording is blocked with the Settings button; (b) lock the screen mid-session → recording continues and a `.background` then `.foreground` event bracket the locked window in the `.lct`; (c) force-quit mid-recording → next launch rebuilds the laps (recovery) and no completed session's `.lct` is deleted; (d) cancel a session → it does not appear in history.

**Migration pre-ship check (spec §9/§13):** before shipping, copy a real V1 on-device store into a test bundle and open it through `PersistenceController` to confirm existing `LapSession`/`LapData` rows and `@Query` results survive the lightweight migration. If an automated fixture is impractical, run it manually on a device that has pre-upgrade data; the `PersistenceController` backup-and-recreate fallback (Task 2) bounds the risk if migration ever fails.
