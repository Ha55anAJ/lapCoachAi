// TelemetryTypes.swift
// LapCoachAI — value types for the recording telemetry pipeline.
// These are the frozen cross-task contract; keep field names/order stable.

import Foundation
import simd

/// Seconds since the session anchor, monotonic (see ClockSync / spec §6.2).
typealias SessionTime = Double

struct GPSSample: Equatable {
    var t: SessionTime
    var latitude: Double
    var longitude: Double
    var altitude: Double
    var speed: Double            // m/s (<0 if invalid)
    var speedAccuracy: Double
    var course: Double           // degrees 0..<360 (<0 if invalid)
    var courseAccuracy: Double
    var horizontalAccuracy: Double
    var verticalAccuracy: Double
}

struct MotionSample: Equatable {
    var t: SessionTime
    var userAccel: SIMD3<Float>      // g, gravity removed
    var rotationRate: SIMD3<Float>   // rad/s
    var attitude: SIMD4<Float>       // quaternion, lane0 = w, lane1 = x, lane2 = y, lane3 = z
}

enum TelemetryEventKind: UInt8 { case lapCrossing = 1, background = 2, foreground = 3, gpsGap = 4, stationary = 5 }

struct TelemetryEvent: Equatable {
    var t: SessionTime
    var kind: TelemetryEventKind
    var lapNumber: UInt16
    var flags: UInt8             // bit0 = isOutLap, bit1 = isComplete
}

struct ReanchorRecord: Equatable { var wallEpoch: Double; var uptime: Double }

struct QualityRecord: Equatable {
    var t: SessionTime
    var vibrationRMS: Float
    var clipCount: UInt16
    var backgrounded: Bool
    var thermalState: UInt8
}

struct TelemetryHeader: Equatable {
    var formatVersion: UInt16    // = 1
    var sessionUUID: UUID
    var anchorWallEpoch: Double
    var anchorUptime: Double
}
