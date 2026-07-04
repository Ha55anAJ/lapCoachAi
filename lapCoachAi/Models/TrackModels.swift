// TrackModels.swift
// LapCoachAI - SwiftData models for tracks and their timing gates (recording foundation)

import Foundation
import SwiftData

/// A track a session can be recorded at. One entity per physical circuit.
@Model
final class TrackModel {
    var id: UUID
    var name: String
    var createdAt: Date
    var userId: String?

    // Seeded from the old hardcoded Track.sampleTracks so provisional gates can be derived.
    var legacyStartLat: Double?
    var legacyStartLon: Double?

    @Relationship(deleteRule: .cascade, inverse: \TrackGate.track)
    var gates: [TrackGate] = []

    init(
        id: UUID = UUID(),
        name: String,
        createdAt: Date = Date(),
        userId: String? = nil,
        legacyStartLat: Double? = nil,
        legacyStartLon: Double? = nil
    ) {
        self.id = id
        self.name = name
        self.createdAt = createdAt
        self.userId = userId
        self.legacyStartLat = legacyStartLat
        self.legacyStartLon = legacyStartLon
    }
}

/// A timing gate line on a track. One entity serves the start/finish line now and
/// sector splits later (`kind`). Only `startFinish` (kind 0) is used in this sub-project.
@Model
final class TrackGate {
    var id: UUID
    var track: TrackModel?
    var kind: Int              // 0 = startFinish, 1 = sector
    var orderIndex: Int        // sector ordering; 0 for start/finish
    var aLat: Double
    var aLon: Double
    var bLat: Double
    var bLon: Double
    var expectedBearing: Double // expected crossing course, degrees 0..<360
    var needsCalibration: Bool  // true until a clean drive-through captures the real line

    init(
        id: UUID = UUID(),
        track: TrackModel? = nil,
        kind: Int = 0,
        orderIndex: Int = 0,
        aLat: Double = 0,
        aLon: Double = 0,
        bLat: Double = 0,
        bLon: Double = 0,
        expectedBearing: Double = 0,
        needsCalibration: Bool = true
    ) {
        self.id = id
        self.track = track
        self.kind = kind
        self.orderIndex = orderIndex
        self.aLat = aLat
        self.aLon = aLon
        self.bLat = bLat
        self.bLon = bLon
        self.expectedBearing = expectedBearing
        self.needsCalibration = needsCalibration
    }
}
