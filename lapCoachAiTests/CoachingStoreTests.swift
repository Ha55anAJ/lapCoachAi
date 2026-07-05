// CoachingStoreTests.swift
// LapCoachAI (SP4) — unique-by-sessionId upsert + userId-scoped queries (spec §5.4).

import Testing
import Foundation
import SwiftData
@testable import lapCoachAi

@MainActor
@Suite("CoachingStore", .serialized)
struct CoachingStoreTests {
    private func ctx() throws -> ModelContext {
        let schema = Schema([LapSession.self, LapData.self, TrackModel.self, TrackGate.self, CoachingSession.self])
        let c = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: true))
        return ModelContext(c)
    }
    private let track = UUID()
    private func tip() -> CoachTip { CoachTip(cornerIndex: 0, kind: .gripUnused, headline: "Turn 1", phrasing: "x", source: .template) }
    private func metric() -> CornerMetric { CornerMetric(cornerIndex: 0, minSpeed: 15, throughTimeS: 2, gripUsage: 0.8, timeDeltaS: 0.2, apexRadius: 40, schemaTag: 1) }

    @Test func upsertIsUniqueBySessionId() throws {
        let store = CoachingStore(context: try ctx())
        let sid = UUID()
        store.upsert(sessionId: sid, trackId: track, userId: "u", date: Date(), tips: [tip()], metrics: [metric()])
        store.upsert(sessionId: sid, trackId: track, userId: "u", date: Date(), tips: [tip(), tip()], metrics: [metric()])
        #expect(store.history(forTrack: track, userId: "u").count == 1)   // updated, not duplicated
    }

    @Test func queriesAreUserScoped() throws {
        let store = CoachingStore(context: try ctx())
        store.upsert(sessionId: UUID(), trackId: track, userId: "a", date: Date(), tips: [tip()], metrics: [metric()])
        store.upsert(sessionId: UUID(), trackId: track, userId: "b", date: Date(), tips: [tip()], metrics: [metric()])
        #expect(store.history(forTrack: track, userId: "a").count == 1)
        #expect(store.latest(forTrack: track, userId: "b") != nil)
    }
}
