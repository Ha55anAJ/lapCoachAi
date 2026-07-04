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

    /// Delete a session row (and, by cascade, its laps). Used by RecordingCoordinator.cancel().
    func deleteSession(id: UUID) throws {
        let d = FetchDescriptor<LapSession>(predicate: #Predicate { $0.id == id })
        guard let session = try modelContext.fetch(d).first else { return }
        modelContext.delete(session)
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
