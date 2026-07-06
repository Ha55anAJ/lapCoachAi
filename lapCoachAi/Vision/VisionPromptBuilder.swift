// VisionPromptBuilder.swift
// LapCoachAI (SP6) — pure builder for the instruction that accompanies a corner frame. The model is
// steered to DESCRIBE what's visible and forbidden from quoting numbers (the UI owns the numbers),
// which keeps the visual read grounded the same way the text coaching's GroundingGate does.

import Foundation

enum VisionPromptBuilder {
    static func prompt(for c: CornerVisionContext) -> String {
        var facts = ["minimum speed about \(c.minSpeedKmh) km/h"]
        if let b = c.brakeNote { facts.append(b) }
        if let l = c.lineNote { facts.append(l) }

        return [
            "You are a kart racing coach studying one onboard video frame taken at the apex of Turn \(c.turnNumber), a \(c.side)-hand corner.",
            "Telemetry for this corner: \(facts.joined(separator: "; ")).",
            "Describe only what is VISIBLE in this frame: where the kart is placed on the track, the racing line and the turn-in / apex point relative to the kerbs, and the kart's attitude. Tie it to the telemetry qualitatively.",
            "Do NOT state any lap times, speeds, or distances — those are shown to the driver separately. Keep it to 1–2 sentences of direct, actionable observation."
        ].joined(separator: " ")
    }
}
