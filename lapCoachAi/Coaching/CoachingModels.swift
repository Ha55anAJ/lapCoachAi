// CoachingModels.swift
// LapCoachAI (SP4) — grounded coaching finding types. `Evidence` is the ONLY source of displayed numbers.

import Foundation

enum FindingKind: String, Codable, Equatable { case lowMinSpeed, gripUnused, biggestLoss, brakingTooEarly }

struct Evidence: Codable, Equatable { var label: String; var value: Double; var unit: String }

struct CoachingFinding: Equatable {
    var cornerIndex: Int
    var kind: FindingKind
    var timeLostS: Double
    var evidence: [Evidence]
    var confidence: GConfidence
}
