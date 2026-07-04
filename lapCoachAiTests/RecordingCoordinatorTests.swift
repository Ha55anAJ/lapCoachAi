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
        #expect(try env.session() == nil)   // cancel() now deletes the row (Task 16)
    }
}
