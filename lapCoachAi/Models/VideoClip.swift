// VideoClip.swift
// LapCoachAI (SP5) — one persisted video clip per session (copied file + sync offset). Spec §5.2.

import Foundation
import SwiftData

@Model final class VideoClip {
    @Attribute(.unique) var sessionId: UUID
    var id: UUID = UUID()
    var relativePath: String
    var offsetSeconds: Double
    var durationSeconds: Double
    var sourceRaw: String
    var aligned: Bool
    var createdEpoch: Double = 0
    var schemaTag: Int = 1

    init(sessionId: UUID, relativePath: String, offsetSeconds: Double, durationSeconds: Double,
         sourceRaw: String, aligned: Bool) {
        self.sessionId = sessionId
        self.relativePath = relativePath
        self.offsetSeconds = offsetSeconds
        self.durationSeconds = durationSeconds
        self.sourceRaw = sourceRaw
        self.aligned = aligned
    }

    var source: VideoSource { VideoSource(rawValue: sourceRaw) ?? .manualImport }
}
