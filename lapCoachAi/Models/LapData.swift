// LapData.swift
// LapCoachAI - SwiftData model for individual lap data within a session

import Foundation
import SwiftData

@Model
final class LapData {
    var lapNumber: Int
    var lapTime: Double // in seconds
    var maxSpeed: Double // meters per second
    var avgSpeed: Double // meters per second
    
    // Relationship back to session
    var session: LapSession?
    
    init(lapNumber: Int, lapTime: Double, maxSpeed: Double, avgSpeed: Double) {
        self.lapNumber = lapNumber
        self.lapTime = lapTime
        self.maxSpeed = maxSpeed
        self.avgSpeed = avgSpeed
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
