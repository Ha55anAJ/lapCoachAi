// CoachingViewModel.swift
// LapCoachAI (SP4) — analyze SP3 outputs → narrate (NIM or template) → upsert a snapshot; briefing + progress.

import Foundation
import SwiftData
import Combine

@MainActor
final class CoachingViewModel: ObservableObject {
    @Published private(set) var tips: [CoachTip] = []
    @Published private(set) var isGenerating = false

    private let container: ModelContainer
    private let narrator: CoachNarrator

    init(container: ModelContainer, narrator: CoachNarrator) {
        self.container = container
        self.narrator = narrator
    }

    func generate(session: LapSession, corners: [Corner], cornerDynamics: [CornerDynamics],
                  cornerBests: [CornerBest], perCornerDeltas: [Double], couplingConfidence: GConfidence) async {
        isGenerating = true
        defer { isGenerating = false }
        let findings = CoachingAnalyzer.analyze(corners: corners, cornerDynamics: cornerDynamics,
                                                cornerBests: cornerBests, perCornerDeltas: perCornerDeltas,
                                                couplingConfidence: couplingConfidence)
        let generated = await narrator.narrate(findings, context: CoachContext(trackName: session.trackName))
        tips = generated
        let metrics = buildMetrics(corners: corners, cornerDynamics: cornerDynamics,
                                   cornerBests: cornerBests, perCornerDeltas: perCornerDeltas)
        CoachingStore(context: container.mainContext).upsert(
            sessionId: session.id, trackId: session.trackId, userId: session.userId, date: session.date,
            tips: generated, metrics: metrics)
    }

    func briefing(forTrack trackId: UUID?, userId: String?) -> [CoachTip] {
        guard let latest = CoachingStore(context: container.mainContext).latest(forTrack: trackId, userId: userId),
              let data = latest.tipsJSON.data(using: .utf8),
              let tips = try? JSONDecoder().decode([CoachTip].self, from: data) else { return [] }
        return tips
    }

    func progress(forTrack trackId: UUID?, userId: String?, metric: TrendMetric) -> [CornerTrend] {
        let history = CoachingStore(context: container.mainContext).history(forTrack: trackId, userId: userId)
        return ProgressTracker.trends(ProgressTracker.snapshots(history), metric: metric)
    }

    private func buildMetrics(corners: [Corner], cornerDynamics: [CornerDynamics],
                              cornerBests: [CornerBest], perCornerDeltas: [Double]) -> [CornerMetric] {
        corners.enumerated().map { (i, c) in
            let dyn = cornerDynamics.first { $0.cornerIndex == c.index }
            let best = cornerBests.first { $0.cornerIndex == c.index }
            return CornerMetric(cornerIndex: c.index, minSpeed: c.minSpeed,
                                throughTimeS: best?.fastestTime ?? 0, gripUsage: dyn?.peakGripUsage,
                                timeDeltaS: i < perCornerDeltas.count ? perCornerDeltas[i] : 0,
                                apexRadius: c.apexRadius, schemaTag: 1)
        }
    }
}
