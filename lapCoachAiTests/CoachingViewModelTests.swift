// CoachingViewModelTests.swift
// LapCoachAI (SP4) — generate → narrate → upsert; briefing round-trip (spec §5.6).

import Testing
import Foundation
import SwiftData
@testable import lapCoachAi

@MainActor
@Suite("CoachingViewModel", .serialized)
struct CoachingViewModelTests {
    private func container() throws -> ModelContainer {
        let schema = Schema([LapSession.self, LapData.self, TrackModel.self, TrackGate.self, CoachingSession.self])
        return try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: true))
    }
    private func corner(_ i: Int, minSpeed: Double) -> Corner {
        Corner(index: i, side: .right, entryS: 0, apexS: 20, exitS: 40, apexRadius: 40, minSpeed: minSpeed,
               minSpeedS: 20, radiusConfidence: .ok, resolution: .ok)
    }
    private func dyn(_ i: Int) -> CornerDynamics {
        CornerDynamics(cornerIndex: i, entryLonG: -0.3, apexLatG: -0.6, peakLatG: 0.6, braking: nil,
                       peakGripUsage: 0.7, gripLeft: 0.3, confidence: .ok)
    }
    private func best(_ i: Int, bestMin: Double) -> CornerBest {
        CornerBest(cornerIndex: i, bestMinSpeed: bestMin, bestMinSpeedLap: 2, fastestTime: 2.0, fastestTimeLap: 2)
    }

    @Test func generatePersistsTipsAndUpserts() async throws {
        let c = try container()
        let track = UUID()
        let session = LapSession(id: UUID(), trackName: "T", date: Date(), totalLaps: 1, bestLapTime: 40,
                                 telemetryFileName: "x.lct", trackId: track, state: "complete")
        let vm = CoachingViewModel(container: c, narrator: TemplateCoachNarrator())
        await vm.generate(session: session, corners: [corner(0, minSpeed: 15)], cornerDynamics: [dyn(0)],
                          cornerBests: [best(0, bestMin: 18)], perCornerDeltas: [0.3], couplingConfidence: .ok)
        #expect(!vm.tips.isEmpty)

        // Regenerate → upsert (still one row).
        await vm.generate(session: session, corners: [corner(0, minSpeed: 15)], cornerDynamics: [dyn(0)],
                          cornerBests: [best(0, bestMin: 18)], perCornerDeltas: [0.3], couplingConfidence: .ok)
        let store = CoachingStore(context: c.mainContext)
        #expect(store.history(forTrack: track, userId: session.userId).count == 1)
        #expect(!vm.briefing(forTrack: track, userId: session.userId).isEmpty)
    }
}
