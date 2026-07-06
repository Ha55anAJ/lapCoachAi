// VisionModels.swift
// LapCoachAI (SP6) — value types for the per-corner "Visual Read": the telemetry context handed to
// the VLM alongside a frame, the grounded observation it returns, and the per-corner UI state.

import Foundation

/// Telemetry context that accompanies a corner's onboard frame. Numbers here are shown to the model
/// as qualitative facts; the UI renders the authoritative numbers separately (the model is told not
/// to quote figures — see VisionPromptBuilder).
struct CornerVisionContext: Equatable {
    var cornerIndex: Int      // internal 0-based corner id (matches Corner.index)
    var turnNumber: Int       // 1-based, for display ("Turn 3")
    var side: String          // "left" / "right"
    var minSpeedKmh: Int
    var brakeNote: String?    // qualitative, e.g. "slower than your best through here"
    var lineNote: String?     // qualitative, e.g. "grip still in hand at the apex"
}

/// A grounded visual read of one corner.
struct VisionObservation: Equatable, Codable {
    var cornerIndex: Int
    var text: String
}

/// Per-corner on-demand UI state for the Visual Read.
enum VisionState: Equatable {
    case idle
    case loading
    case done(VisionObservation)
    case failed(String)
}
