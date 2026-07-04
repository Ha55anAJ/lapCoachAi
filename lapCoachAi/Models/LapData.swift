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

// MARK: - Track Model for GPS Lap Timing (Phase 1B)
// Retained as-is: RecordSessionView still consumes Track.sampleTracks. Replacement
// by TrackModel in the view/view-model is a later task, not this schema change.

struct Track: Identifiable, Codable, Hashable {
    let id: UUID
    let name: String
    let startLatitude: Double
    let startLongitude: Double
    let finishLineRadius: Double

    init(id: UUID = UUID(), name: String, startLatitude: Double, startLongitude: Double, finishLineRadius: Double = 10.0) {
        self.id = id
        self.name = name
        self.startLatitude = startLatitude
        self.startLongitude = startLongitude
        self.finishLineRadius = finishLineRadius
    }

    var startCoordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: startLatitude, longitude: startLongitude)
    }

    var startLocation: CLLocation {
        CLLocation(latitude: startLatitude, longitude: startLongitude)
    }
}

extension Track {
    static let sampleTracks: [Track] = [
        Track(name: "ProKart Karachi", startLatitude: 24.926100, startLongitude: 67.092800, finishLineRadius: 15.0),
        Track(name: "Dubai Kartdrome", startLatitude: 25.050200, startLongitude: 55.241600, finishLineRadius: 12.0),
        Track(name: "Bahrain Karting Circuit", startLatitude: 26.032500, startLongitude: 50.510600, finishLineRadius: 15.0),
        Track(name: "Test Track (Current Location)", startLatitude: 37.3352, startLongitude: -122.0096, finishLineRadius: 10.0)
    ]
}
