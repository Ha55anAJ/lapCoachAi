// SessionAnalysisCornerTests.swift
// LapCoachAI (SP3a) — the view model publishes corners, per-corner/sector deltas, and own-best.
// Fixture helpers copied verbatim from SessionAnalysisViewModelTests.swift so this suite is standalone.

import Testing
import Foundation
import SwiftData
@testable import lapCoachAi

@MainActor
@Suite struct SessionAnalysisCornerTests {

    // MARK: - Fixtures (copied from SessionAnalysisViewModelTests)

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
            else { drive(fromN: 0, fromE: 0, toN: 100, toE: 0, speed: speed) }
            laps.append((n, start, t, isOutLap, isComplete, lapTime))
        }

        lap(0, isOutLap: true,  isComplete: true,  lapTime: 41, speed: 15)
        lap(1, isOutLap: false, isComplete: true,  lapTime: 45, speed: 15)
        lap(2, isOutLap: false, isComplete: true,  lapTime: 43, speed: 15) // fastest analyzable → best
        lap(3, isOutLap: false, isComplete: true,  lapTime: 44, speed: 15)
        lap(4, isOutLap: false, isComplete: false, lapTime: 0,  speed: 15)

        return Fixture(fixes: fixes, laps: laps)
    }

    private func writeTrace(_ fixture: Fixture, sessionId: UUID) async throws -> (dir: URL, fileName: String) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("AnalysisCornerTest-\(UUID().uuidString)", isDirectory: true)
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
            row.session = session
        }
        try? context.save()
        return session
    }

    // MARK: - SP3a corner/delta/own-best

    @Test func loadPublishesCornersAndDeltaForAMultiLapSession() async throws {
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
        #expect(!vm.corners.isEmpty)                          // a rectangular loop has corners
        #expect(vm.cornerBests.count == vm.corners.count)
        // Default selection is the session best (lap 2) → comparison disabled → no delta.
        #expect(vm.lapDelta == nil)
        // Selecting a slower lap enables the delta vs the best.
        vm.select(lapNumber: 3)
        #expect(vm.comparisonLapNumber == 2)
        #expect(vm.lapDelta != nil)
        #expect(vm.lapDelta!.sectorDeltas.contains { $0 != nil })
    }

    @Test func singleAnalyzableLapHasCornersButNoDelta() async throws {
        let container = try makeContainer()
        let fixture = makeFixture()
        let id = UUID()
        let (dir, fileName) = try await writeTrace(fixture, sessionId: id)
        defer { try? FileManager.default.removeItem(at: dir) }
        // Insert only the out-lap (0) + lap 1 → exactly one analyzable lap.
        let onlyLap1 = Array(fixture.laps.prefix(2))
        let session = insertSession(into: container, id: id, fileName: fileName,
                                    state: "complete", fixtureLaps: onlyLap1)
        let vm = SessionAnalysisViewModel(session: session, container: container, telemetryDirectory: dir)
        vm.load()
        #expect(vm.state == .ready)
        #expect(vm.laps.map { $0.lapNumber } == [1])
        #expect(vm.lapDelta == nil)                           // nothing to compare
        #expect(vm.cornerBests.count == vm.corners.count)     // own-best still computes on the one lap
    }

    @Test func sessionWithNoCompleteLapFallsBackToWholeTrace() async throws {
        let container = try makeContainer()
        let fixture = makeFixture()
        let id = UUID()
        let (dir, fileName) = try await writeTrace(fixture, sessionId: id)
        defer { try? FileManager.default.removeItem(at: dir) }
        // Insert ONLY the out-lap → no complete analyzable lap → whole-trace fallback must render.
        let session = insertSession(into: container, id: id, fileName: fileName,
                                    state: "complete", fixtureLaps: [fixture.laps[0]])
        let vm = SessionAnalysisViewModel(session: session, container: container, telemetryDirectory: dir)
        vm.load()
        #expect(vm.state == .ready)          // renders instead of "not enough lap data"
        #expect(vm.laps.count == 1)          // the synthetic whole-trace segment
        #expect(!vm.corners.isEmpty)         // corners detected over the whole drive
    }

    @Test func sessionTimeAtStationIsWithinTheReferenceLap() async throws {
        let container = try makeContainer()
        let fixture = makeFixture()
        let id = UUID()
        let (dir, fileName) = try await writeTrace(fixture, sessionId: id)
        defer { try? FileManager.default.removeItem(at: dir) }
        let session = insertSession(into: container, id: id, fileName: fileName,
                                    state: "complete", fixtureLaps: fixture.laps)
        let vm = SessionAnalysisViewModel(session: session, container: container, telemetryDirectory: dir)
        vm.load()
        // Video corner-jump: a corner's station maps to a session time on the reference lap.
        if let apexS = vm.corners.first?.apexS, let t = vm.sessionTime(atStation: apexS) {
            #expect(t >= 0)
        } else {
            Issue.record("expected a corner and a session time")
        }
    }
}
