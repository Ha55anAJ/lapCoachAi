// SessionAnalysisViewModelTests.swift
// LapCoachAI — drives SessionAnalysisViewModel.load()/select() over an in-memory
// ModelContainer + a synthetic .lct written via TelemetryWriter (mirrors SessionRecoveryTests).

import Testing
import Foundation
import SwiftData
@testable import lapCoachAi

@MainActor
@Suite struct SessionAnalysisViewModelTests {

    // MARK: - Fixtures

    private func makeContainer() throws -> ModelContainer {
        let schema = Schema([LapSession.self, LapData.self, TrackModel.self, TrackGate.self])
        return try ModelContainer(for: schema,
                                  configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    }

    private struct Fixture {
        var fixes: [GPSSample]
        var laps: [(lapNumber: Int, startT: Double, endT: Double,
                    isOutLap: Bool, isComplete: Bool, lapTime: Double)]
    }

    /// An out-lap + three complete rectangular loops (each ~400 m, past the analyzable
    /// minimum) + a stop-mid-lap partial. lapTimes make lap 2 the fastest (session best),
    /// lap 3 second, lap 1 slowest. Built in a metres frame at (0,0) so cos(lat)=1.
    private func makeFixture() -> Fixture {
        let m = 1.0 / 111_320.0   // metres → degrees near the origin
        var fixes: [GPSSample] = []
        var t = 0.0

        func bearing(_ dN: Double, _ dE: Double) -> Double {
            let deg = atan2(dE, dN) * 180 / .pi
            return deg < 0 ? deg + 360 : deg
        }
        func drive(fromN: Double, fromE: Double, toN: Double, toE: Double, speed: Double) {
            let dN = toN - fromN, dE = toE - fromE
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
                                       altitude: 10,
                                       speed: speed, speedAccuracy: 1,
                                       course: course, courseAccuracy: 5,
                                       horizontalAccuracy: 5, verticalAccuracy: 5))
            }
        }
        // A closed 100 m × 100 m loop (perimeter 400 m) starting/ending at the origin.
        func loop(speed: Double) {
            drive(fromN: 0,   fromE: 0,   toN: 100, toE: 0,   speed: speed) // N
            drive(fromN: 100, fromE: 0,   toN: 100, toE: 100, speed: speed) // E
            drive(fromN: 100, fromE: 100, toN: 0,   toE: 100, speed: speed) // S
            drive(fromN: 0,   fromE: 100, toN: 0,   toE: 0,   speed: speed) // W
        }

        var laps: [(lapNumber: Int, startT: Double, endT: Double,
                    isOutLap: Bool, isComplete: Bool, lapTime: Double)] = []
        func lap(_ n: Int, isOutLap: Bool, isComplete: Bool, lapTime: Double, speed: Double) {
            let start = t
            if isComplete { loop(speed: speed) }
            else { drive(fromN: 0, fromE: 0, toN: 100, toE: 0, speed: speed) } // half a loop, never closed
            laps.append((n, start, t, isOutLap, isComplete, lapTime))
        }

        lap(0, isOutLap: true,  isComplete: true,  lapTime: 41, speed: 15) // out-lap (fastest time, still excluded)
        lap(1, isOutLap: false, isComplete: true,  lapTime: 45, speed: 15)
        lap(2, isOutLap: false, isComplete: true,  lapTime: 43, speed: 15) // fastest analyzable → session best
        lap(3, isOutLap: false, isComplete: true,  lapTime: 44, speed: 15)
        lap(4, isOutLap: false, isComplete: false, lapTime: 0,  speed: 15) // partial, ~100 m

        return Fixture(fixes: fixes, laps: laps)
    }

    /// Writes the fixture's fixes to a finalized .lct and returns (dir, fileName).
    private func writeTrace(_ fixture: Fixture, sessionId: UUID) async throws -> (dir: URL, fileName: String) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("AnalysisTest-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let fileName = "\(sessionId.uuidString).lct"
        let header = TelemetryHeader(formatVersion: 1, sessionUUID: sessionId,
                                     anchorWallEpoch: 1_700_000_000, anchorUptime: 1_000)
        let writer = try TelemetryWriter(fileURL: dir.appendingPathComponent(fileName), header: header)
        for f in fixture.fixes { await writer.appendGPS(f) }
        _ = try await writer.finalize()
        return (dir, fileName)
    }

    @discardableResult
    private func insertSession(into container: ModelContainer,
                              id: UUID,
                              fileName: String?,
                              state: String,
                              fixtureLaps: [(lapNumber: Int, startT: Double, endT: Double,
                                             isOutLap: Bool, isComplete: Bool, lapTime: Double)]) -> LapSession {
        let context = container.mainContext
        let session = LapSession(id: id, trackName: "Synthetic", date: Date(),
                                 totalLaps: 3, bestLapTime: 43,
                                 telemetryFileName: fileName, trackId: nil, state: state)
        context.insert(session)
        for l in fixtureLaps {
            let row = LapData(lapNumber: l.lapNumber, lapTime: l.lapTime,
                              maxSpeed: 16, avgSpeed: 15,
                              startT: l.startT, endT: l.endT,
                              isComplete: l.isComplete, isOutLap: l.isOutLap)
            context.insert(row)
            row.session = session   // sets the inverse; row joins session.lapData
        }
        try? context.save()
        return session
    }

    // MARK: - Empty states

    @Test func loadWithoutTraceIsNoTelemetry() throws {
        let container = try makeContainer()
        let session = insertSession(into: container, id: UUID(), fileName: nil,
                                    state: "complete", fixtureLaps: makeFixture().laps)
        let vm = SessionAnalysisViewModel(session: session, container: container,
                                          telemetryDirectory: FileManager.default.temporaryDirectory)
        vm.load()
        #expect(vm.state == .noTelemetry)
        #expect(vm.laps.isEmpty)
        #expect(vm.renderedLap == nil)
    }

    @Test func loadRecordingSessionIsNoTelemetry() async throws {
        let container = try makeContainer()
        let fixture = makeFixture()
        let id = UUID()
        let (dir, fileName) = try await writeTrace(fixture, sessionId: id)
        defer { try? FileManager.default.removeItem(at: dir) }
        // A real trace exists, but the session is still "recording" → excluded (spec §9).
        let session = insertSession(into: container, id: id, fileName: fileName,
                                    state: "recording", fixtureLaps: fixture.laps)
        let vm = SessionAnalysisViewModel(session: session, container: container, telemetryDirectory: dir)
        vm.load()
        #expect(vm.state == .noTelemetry)
    }

    @Test func loadMissingFileIsError() throws {
        let container = try makeContainer()
        let session = insertSession(into: container, id: UUID(), fileName: "does-not-exist.lct",
                                    state: "complete", fixtureLaps: makeFixture().laps)
        let vm = SessionAnalysisViewModel(session: session, container: container,
                                          telemetryDirectory: FileManager.default.temporaryDirectory)
        vm.load()
        #expect(vm.state == .error("Telemetry unavailable for this session"))
    }

    // MARK: - Happy path

    @Test func loadReadyBuildsSectorTableIdealAndComparison() async throws {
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
        // out-lap (0) + partial (4) excluded → laps 1,2,3 remain, sorted by lapNumber.
        #expect(vm.laps.map { $0.lapNumber } == [1, 2, 3])
        #expect(vm.sectorTable.map { $0.lap } == [1, 2, 3])
        #expect(vm.idealLap != nil)
        #expect(vm.renderedLap != nil)

        // Default selection = fastest analyzable (lap 2 = session best) → comparison disabled.
        #expect(vm.selectedLapNumber == 2)
        #expect(vm.comparisonLapNumber == nil)
        #expect(vm.comparisonRendered == nil)

        // Selecting a slower lap enables comparison against the session best (lap 2).
        vm.select(lapNumber: 3)
        #expect(vm.selectedLapNumber == 3)
        #expect(vm.comparisonLapNumber == 2)
        #expect(vm.comparisonRendered != nil)
        #expect(vm.renderedLap?.lapNumber == 3)

        // Selecting the best lap again disables comparison (best-vs-best would be all zeros).
        vm.select(lapNumber: 2)
        #expect(vm.selectedLapNumber == 2)
        #expect(vm.comparisonLapNumber == nil)
        #expect(vm.comparisonRendered == nil)

        // An out-of-range selection is ignored, not fatal.
        vm.select(lapNumber: 99)
        #expect(vm.selectedLapNumber == 2)
    }
}
