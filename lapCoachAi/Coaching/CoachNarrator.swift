// CoachNarrator.swift
// LapCoachAI (SP4) — tip types, the app-rendered headline (numbers come from evidence, never the LLM),
// and the deterministic offline TemplateCoachNarrator (the always-available floor). Spec §5.2.

import Foundation

enum TipSource: String, Codable, Equatable { case ai, template }

struct CoachTip: Equatable, Codable {
    var cornerIndex: Int?
    var kind: FindingKind
    var headline: String
    var phrasing: String
    var source: TipSource
}

struct CoachContext: Equatable { var trackName: String }

protocol CoachNarrator { func narrate(_ findings: [CoachingFinding], context: CoachContext) async -> [CoachTip] }

/// App-rendered headline — the only place numbers reach the UI, straight from finding evidence.
enum CoachHeadline {
    static func make(_ f: CoachingFinding) -> String {
        let turn = "Turn \(f.cornerIndex + 1)"
        let parts = f.evidence.map { e -> String in
            let v = e.value == e.value.rounded() ? String(Int(e.value)) : String(e.value)
            return "\(v) \(e.unit)"
        }
        return ([turn] + parts).joined(separator: " · ")
    }
}

/// Deterministic per-kind phrasing (no numerals — numbers live in the headline). Offline, and the
/// fallback whenever NIM phrasing fails the grounding gate.
struct TemplateCoachNarrator: CoachNarrator {
    func narrate(_ findings: [CoachingFinding], context: CoachContext) async -> [CoachTip] {
        findings.map { f in
            CoachTip(cornerIndex: f.cornerIndex, kind: f.kind,
                     headline: CoachHeadline.make(f), phrasing: Self.phrase(f.kind), source: .template)
        }
    }
    static func phrase(_ kind: FindingKind) -> String {
        switch kind {
        case .lowMinSpeed:     return "Carry more entry speed here — you're slower through this corner than your best."
        case .gripUnused:      return "You have grip in hand here — commit more through the middle of the corner."
        case .biggestLoss:     return "This is where you're losing the most time — focus your next run here."
        case .brakingTooEarly: return "You're on the brakes early — trail in later and let the car roll."
        }
    }
}
