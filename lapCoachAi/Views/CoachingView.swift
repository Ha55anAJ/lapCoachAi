// CoachingView.swift
// LapCoachAI (SP4) — post-session coaching tips, per-corner progress trends, and the pre-session
// briefing card. The pure CoachTipRowModel carries the row formatting (unit-tested). Spec §6.

import SwiftUI
import Charts
import SwiftData

struct CoachTipRowModel: Equatable {
    let title: String
    let body: String
    let isAI: Bool
    static func make(_ tip: CoachTip) -> CoachTipRowModel {
        CoachTipRowModel(title: tip.headline, body: tip.phrasing, isAI: tip.source == .ai)
    }
}

// MARK: - Post-session coaching

struct CoachingView: View {
    let session: LapSession
    @ObservedObject var analysis: SessionAnalysisViewModel
    @StateObject private var vm: CoachingViewModel

    init(session: LapSession, analysis: SessionAnalysisViewModel, container: ModelContainer) {
        self.session = session
        self.analysis = analysis
        let narrator: CoachNarrator = NIMConfig.load()
            .map { NIMCoachNarrator(client: NvidiaNIMClient(config: $0)) } ?? TemplateCoachNarrator()
        _vm = StateObject(wrappedValue: CoachingViewModel(container: container, narrator: narrator))
    }

    private var rows: [CoachTipRowModel] { vm.tips.map(CoachTipRowModel.make) }
    private var anyTemplate: Bool { vm.tips.contains { $0.source == .template } }

    var body: some View {
        List {
            if rows.isEmpty {
                ContentUnavailableView("No coaching yet", systemImage: "flag.checkered",
                                       description: Text("No clear coachable issues on this run — or the analysis is still loading."))
            } else {
                Section {
                    ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(row.title).font(.subheadline.bold())
                                Spacer()
                                if !row.isAI { Image(systemName: "wifi.slash").font(.caption2).foregroundStyle(.secondary) }
                            }
                            Text(row.body).font(.callout).foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 2)
                    }
                } footer: {
                    if anyTemplate { Text("Some tips are offline (template) — add a NIM key for natural coaching.") }
                }
                Section {
                    NavigationLink("Progress over sessions") {
                        ProgressChartView(vm: vm, trackId: session.trackId, userId: session.userId)
                    }
                }
            }
        }
        .navigationTitle("Coaching")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await vm.generate(session: session, corners: analysis.corners, cornerDynamics: analysis.cornerDynamics,
                              cornerBests: analysis.cornerBests, perCornerDeltas: analysis.perCornerDeltas(),
                              couplingConfidence: analysis.couplingConfidence)
        }
    }
}

// MARK: - Progress trends

struct ProgressChartView: View {
    @ObservedObject var vm: CoachingViewModel
    let trackId: UUID?
    let userId: String?

    private var trends: [CornerTrend] { vm.progress(forTrack: trackId, userId: userId, metric: .minSpeed) }

    var body: some View {
        List {
            if trends.isEmpty {
                ContentUnavailableView("Not enough history", systemImage: "chart.line.uptrend.xyaxis",
                                       description: Text("Record this track a few more times to see per-corner trends."))
            } else {
                ForEach(Array(trends.enumerated()), id: \.offset) { _, t in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("Turn \(t.cornerIndex + 1) min speed").font(.subheadline)
                            Spacer()
                            Image(systemName: t.improving ? "arrow.up.right" : "arrow.down.right")
                                .foregroundStyle(t.improving ? Color.green : Color.red)
                        }
                        Chart {
                            ForEach(Array(t.values.enumerated()), id: \.offset) { i, v in
                                LineMark(x: .value("Session", i), y: .value("km/h", v * 3.6))
                                    .foregroundStyle(t.improving ? Color.green : Color.red)
                            }
                        }
                        .frame(height: 70)
                    }
                }
            }
        }
        .navigationTitle("Progress")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Pre-session briefing card (self-fetches the most recent coaching)

struct PreSessionBriefingView: View {
    let container: ModelContainer
    let userId: String?
    @State private var tips: [CoachTip] = []

    var body: some View {
        Group {
            if !tips.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("FROM LAST SESSION").font(.caption2).foregroundStyle(.gray)
                    ForEach(Array(tips.prefix(2).enumerated()), id: \.offset) { _, tip in
                        HStack(alignment: .top, spacing: 6) {
                            Image(systemName: "quote.bubble").font(.caption).foregroundStyle(.orange)
                            Text(tip.headline).font(.caption).foregroundStyle(.white)
                        }
                    }
                }
                .padding()
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.gray.opacity(0.2))
                .cornerRadius(12)
            }
        }
        .onAppear(perform: load)
    }

    private func load() {
        let all = (try? container.mainContext.fetch(FetchDescriptor<CoachingSession>(
            sortBy: [SortDescriptor(\.date, order: .reverse)]))) ?? []
        guard let latest = all.first(where: { $0.userId == userId }),
              let data = latest.tipsJSON.data(using: .utf8),
              let decoded = try? JSONDecoder().decode([CoachTip].self, from: data) else { return }
        tips = decoded
    }
}
