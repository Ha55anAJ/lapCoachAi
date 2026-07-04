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
