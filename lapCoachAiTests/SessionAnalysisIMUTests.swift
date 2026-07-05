// SessionAnalysisIMUTests.swift
// LapCoachAI (SP3b) — the view model publishes per-corner dynamics, a traction fit, and coupling confidence.
// Fixture helpers copied from SessionAnalysisViewModelTests.swift; writeTrace extended to carry motion.

import Testing
import Foundation
import SwiftData
import simd
@testable import lapCoachAi

@MainActor
@Suite struct SessionAnalysisIMUTests {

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
        let m = 1.0 / 111_320.0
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
                fixes.append(GPSSample(t: t, latitude: (fromN + dN * f) * m, longitude: (fromE + dE * f) * m,
                                       altitude: 10, speed: speed, speedAccuracy: 1,
                                       course: course, courseAccuracy: 5, horizontalAccuracy: 5, verticalAccuracy: 5))
            }
        }
        func loop(speed: Double) {
            drive(fromN: 0, fromE: 0, toN: 100, toE: 0, speed: speed)
            drive(fromN: 100, fromE: 0, toN: 100, toE: 100, speed: speed)
            drive(fromN: 100, fromE: 100, toN: 0, toE: 100, speed: speed)
            drive(fromN: 0, fromE: 100, toN: 0, toE: 0, speed: speed)
        }
        var laps: [(lapNumber: Int, startT: Double, endT: Double, isOutLap: Bool, isComplete: Bool, lapTime: Double)] = []
        func lap(_ n: Int, isOutLap: Bool, isComplete: Bool, lapTime: Double, speed: Double) {
            let start = t
            if isComplete { loop(speed: speed) } else { drive(fromN: 0, fromE: 0, toN: 100, toE: 0, speed: speed) }
            laps.append((n, start, t, isOutLap, isComplete, lapTime))
        }
        lap(0, isOutLap: true, isComplete: true, lapTime: 41, speed: 15)
        lap(1, isOutLap: false, isComplete: true, lapTime: 45, speed: 15)
        lap(2, isOutLap: false, isComplete: true, lapTime: 43, speed: 15)
        lap(3, isOutLap: false, isComplete: true, lapTime: 44, speed: 15)
        lap(4, isOutLap: false, isComplete: false, lapTime: 0, speed: 15)
        return Fixture(fixes: fixes, laps: laps)
    }

    private func writeTrace(_ fixture: Fixture, sessionId: UUID) async throws -> (dir: URL, fileName: String) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("AnalysisIMUTest-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let fileName = "\(sessionId.uuidString).lct"
        let header = TelemetryHeader(formatVersion: 1, sessionUUID: sessionId,
                                     anchorWallEpoch: 1_700_000_000, anchorUptime: 1_000)
        let writer = try TelemetryWriter(fileURL: dir.appendingPathComponent(fileName), header: header)
        for f in fixture.fixes { await writer.appendGPS(f) }
        // Synthetic 100 Hz motion across the whole trace (flat mount; gentle yaw so latG is nonzero).
        let tEnd = fixture.fixes.last?.t ?? 0
        var mt = 0.0
        var batch: [MotionSample] = []
        while mt <= tEnd {
            batch.append(MotionSample(t: mt, userAccel: SIMD3<Float>(0, 0, 0),
                                      rotationRate: SIMD3<Float>(0, 0, 0.2),
                                      attitude: SIMD4<Float>(1, 0, 0, 0)))
            mt += 0.01
        }
        let quality = QualityRecord(t: 0, vibrationRMS: 0.02, clipCount: 0, backgrounded: false, thermalState: 0)
        await writer.appendMotionBatch(batch, quality: quality)
        _ = try await writer.finalize()
        return (dir, fileName)
    }

    @discardableResult
    private func insertSession(into container: ModelContainer, id: UUID, fileName: String?, state: String,
                              fixtureLaps: [(lapNumber: Int, startT: Double, endT: Double,
                                             isOutLap: Bool, isComplete: Bool, lapTime: Double)]) -> LapSession {
        let context = container.mainContext
        let session = LapSession(id: id, trackName: "Synthetic", date: Date(), totalLaps: 3, bestLapTime: 43,
                                 telemetryFileName: fileName, trackId: nil, state: state)
        context.insert(session)
        for l in fixtureLaps {
            let row = LapData(lapNumber: l.lapNumber, lapTime: l.lapTime, maxSpeed: 16, avgSpeed: 15,
                              startT: l.startT, endT: l.endT, isComplete: l.isComplete, isOutLap: l.isOutLap)
            context.insert(row)
            row.session = session
        }
        try? context.save()
        return session
    }

    @Test func loadPublishesCornerDynamics() async throws {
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
        #expect(vm.cornerDynamics.count == vm.corners.count)   // one rollup per corner
        #expect(!vm.referenceDyn.isEmpty)                       // dynamics computed for the reference lap
    }
}
