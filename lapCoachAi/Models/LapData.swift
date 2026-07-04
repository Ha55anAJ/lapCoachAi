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
