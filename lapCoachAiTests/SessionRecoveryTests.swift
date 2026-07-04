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
