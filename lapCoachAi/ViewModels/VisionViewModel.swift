// VisionViewModel.swift
// LapCoachAI (SP6) — on-demand per-corner Visual Read state for the Session Map. Holds an optional
// VisionAnalyzer (nil when no vision model is configured → the whole section stays hidden), and a
// per-corner state map the UI observes.

import Foundation
import Combine

@MainActor
final class VisionViewModel: ObservableObject {
    @Published private(set) var states: [Int: VisionState] = [:]   // keyed by Corner.index

    private let analyzer: VisionAnalyzer?
    var isAvailable: Bool { analyzer != nil }

    init(analyzer: VisionAnalyzer?) { self.analyzer = analyzer }

    func state(for cornerIndex: Int) -> VisionState { states[cornerIndex] ?? .idle }

    func analyze(videoURL: URL, offset: Double, duration: Double,
                 sessionTimeAtCorner: Double, context: CornerVisionContext) async {
        guard let analyzer else { return }
        states[context.cornerIndex] = .loading
        let result = await analyzer.analyze(videoURL: videoURL, offset: offset, duration: duration,
                                            sessionTimeAtCorner: sessionTimeAtCorner, context: context)
        switch result {
        case .success(let obs):
            states[context.cornerIndex] = .done(obs)
        case .failure(let why):
            states[context.cornerIndex] = .failed(message(for: why))
        }
    }

    private func message(for why: VisionUnavailable) -> String {
        switch why {
        case .noFootage: return "No video covers this corner."
        case .noFrame:   return "Couldn't read a frame here."
        case .network:   return "Vision model unavailable — try again."
        }
    }
}
