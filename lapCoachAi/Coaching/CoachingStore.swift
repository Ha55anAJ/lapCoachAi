// CoachingStore.swift
// LapCoachAI (SP4) — upsert-by-sessionId + userId-scoped latest/history. Spec §5.4.

import Foundation
import SwiftData

@MainActor
struct CoachingStore {
    let context: ModelContext
    init(context: ModelContext) { self.context = context }

    func upsert(sessionId: UUID, trackId: UUID?, userId: String?, date: Date,
                tips: [CoachTip], metrics: [CornerMetric]) {
        let tipsJSON = (try? String(decoding: JSONEncoder().encode(tips), as: UTF8.self)) ?? "[]"
        let metJSON = (try? String(decoding: JSONEncoder().encode(metrics), as: UTF8.self)) ?? "[]"
        // Fetch-by-sessionId in memory (robust vs #Predicate finickiness on UUID); upsert.
        let all = (try? context.fetch(FetchDescriptor<CoachingSession>())) ?? []
        if let row = all.first(where: { $0.sessionId == sessionId }) {
            row.trackId = trackId; row.userId = userId; row.date = date
            row.tipsJSON = tipsJSON; row.cornerMetricsJSON = metJSON
        } else {
            context.insert(CoachingSession(sessionId: sessionId, trackId: trackId, date: date, userId: userId,
                                           tipsJSON: tipsJSON, cornerMetricsJSON: metJSON))
        }
        try? context.save()
    }

    func history(forTrack trackId: UUID?, userId: String?) -> [CoachingSession] {
        let all = (try? context.fetch(FetchDescriptor<CoachingSession>(
            sortBy: [SortDescriptor(\.date, order: .forward)]))) ?? []
        return all.filter { $0.trackId == trackId && $0.userId == userId }
    }

    func latest(forTrack trackId: UUID?, userId: String?) -> CoachingSession? {
        history(forTrack: trackId, userId: userId).last
    }
}
