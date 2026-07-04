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
