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
