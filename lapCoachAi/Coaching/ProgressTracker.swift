// ProgressTracker.swift
// LapCoachAI (SP4) — per-corner trends across decoded session snapshots. Spec §5.5.

import Foundation

struct CoachingSnapshot: Equatable { var date: Date; var corners: [CornerMetric] }
enum TrendMetric: String, Equatable { case minSpeed, throughTime, timeDelta }
struct CornerTrend: Equatable {
    var cornerIndex: Int
    var metric: TrendMetric
    var values: [Double]
    var improving: Bool
    var deltaOverSpan: Double
}

enum ProgressTracker {
    static func snapshots(_ sessions: [CoachingSession]) -> [CoachingSnapshot] {
        sessions.compactMap { s in
            guard let data = s.cornerMetricsJSON.data(using: .utf8),
                  let corners = try? JSONDecoder().decode([CornerMetric].self, from: data) else { return nil }
            return CoachingSnapshot(date: s.date, corners: corners)
        }.sorted { $0.date < $1.date }
    }

    static func trends(_ snapshots: [CoachingSnapshot], metric: TrendMetric) -> [CornerTrend] {
        let ordered = snapshots.sorted { $0.date < $1.date }
        let indices = Set(ordered.flatMap { $0.corners.map { $0.cornerIndex } }).sorted()
        return indices.compactMap { idx in
            let values = ordered.compactMap { snap -> Double? in
                guard let m = snap.corners.first(where: { $0.cornerIndex == idx }) else { return nil }
                switch metric {
                case .minSpeed: return m.minSpeed
                case .throughTime: return m.throughTimeS
                case .timeDelta: return m.timeDeltaS
                }
            }
            guard values.count >= 2, let first = values.first, let last = values.last else { return nil }
            let delta = last - first
            // minSpeed: higher is better; time metrics: lower is better.
            let improving = metric == .minSpeed ? delta > 0 : delta < 0
            return CornerTrend(cornerIndex: idx, metric: metric, values: values,
                               improving: improving, deltaOverSpan: delta)
        }
    }
}
