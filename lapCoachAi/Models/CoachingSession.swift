// CoachingSession.swift
// LapCoachAI (SP4) — persisted per-session coaching snapshot (the only persisted derived data).
// Unique by sessionId so re-analysis upserts. JSON blobs carry a schemaTag for forward-compatible decode.

import Foundation
import SwiftData

struct CornerMetric: Codable, Equatable {
    var cornerIndex: Int
    var minSpeed: Double
    var throughTimeS: Double
    var gripUsage: Double?
    var timeDeltaS: Double
    var apexRadius: Double?
    var schemaTag: Int = 1
}

@Model final class CoachingSession {
    @Attribute(.unique) var sessionId: UUID
    var id: UUID = UUID()
    var trackId: UUID?
    var date: Date = Date()
    var userId: String?
    var tipsJSON: String = "[]"
    var cornerMetricsJSON: String = "[]"

    init(sessionId: UUID, trackId: UUID?, date: Date, userId: String?, tipsJSON: String, cornerMetricsJSON: String) {
        self.sessionId = sessionId
        self.trackId = trackId
        self.date = date
        self.userId = userId
        self.tipsJSON = tipsJSON
        self.cornerMetricsJSON = cornerMetricsJSON
    }
}
