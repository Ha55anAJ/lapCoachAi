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
        ZStack {
            Theme.Palette.ink.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Space.md) {
                    if rows.isEmpty && vm.isGenerating {
                        // Buffer state: the coach is reading the session — never a silent blank.
                        HStack(spacing: Theme.Space.sm) {
                            ProgressView().tint(Theme.Palette.accent)
                            Text("Analyzing your corners…")
                                .font(Theme.Typo.body(13.5, .semibold))
                                .foregroundStyle(Theme.Palette.muted)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, Theme.Space.xl)
                    } else if rows.isEmpty {
                        emptyState
                    } else {
                        ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                            tipCard(row)
                        }
                        if anyTemplate {
                            Text("Some tips are offline (template) — add a NIM key for natural coaching.")
                                .font(Theme.Typo.body(12))
                                .foregroundStyle(Theme.Palette.muted)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.horizontal, Theme.Space.xs)
                        }
                        progressLink
                    }
                }
                .padding(Theme.Space.md)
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

    // A single coaching tip. AI tips carry a papaya edge + live "AI" pill; template tips read
    // muted with a neutral "OFFLINE" pill (replacing the old wifi.slash glyph).
    private func tipCard(_ row: CoachTipRowModel) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.xs) {
            HStack(alignment: .firstTextBaseline) {
                Text(row.title)
                    .font(Theme.Typo.display(15, .bold))
                    .foregroundStyle(Theme.Palette.text)
                Spacer(minLength: Theme.Space.sm)
                Pill(text: row.isAI ? "AI" : "OFFLINE", kind: row.isAI ? .live : .neutral)
            }
            Text(row.body)
                .font(Theme.Typo.body(13.5))
                .foregroundStyle(row.isAI ? Theme.Palette.text.opacity(0.86) : Theme.Palette.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Theme.Space.md)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).fill(Theme.Palette.carbon))
        .overlay(alignment: .leading) {
            if row.isAI { Rectangle().fill(Theme.Palette.accent).frame(width: 3) }
        }
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).strokeBorder(Theme.Palette.hairline, lineWidth: 1))
    }

    // Promoted "Progress over sessions" — a prominent tappable card instead of a plain list link.
    private var progressLink: some View {
        NavigationLink {
            ProgressChartView(vm: vm, trackId: session.trackId, userId: session.userId)
        } label: {
            HStack(spacing: Theme.Space.md) {
                Image(systemName: "chart.line.uptrend.xyaxis")
                    .font(Theme.Typo.display(16, .semibold))
                    .foregroundStyle(Theme.Palette.accent)
                    .frame(width: 40, height: 40)
                    .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Theme.Palette.elevated))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Progress over sessions")
                        .font(Theme.Typo.display(15, .bold))
                        .foregroundStyle(Theme.Palette.text)
                    Text("Per-corner trends over time")
                        .font(Theme.Typo.body(12))
                        .foregroundStyle(Theme.Palette.muted)
                }
                Spacer(minLength: Theme.Space.sm)
                Image(systemName: "chevron.right")
                    .font(Theme.Typo.body(14, .semibold))
                    .foregroundStyle(Theme.Palette.accent)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .lcCard(padding: Theme.Space.md)
        }
        .buttonStyle(.plain)
    }

    private var emptyState: some View {
        VStack(spacing: Theme.Space.sm) {
            Image(systemName: "flag.checkered")
                .font(.system(size: 34))
                .foregroundStyle(Theme.Palette.muted)
            Text("No coaching yet")
                .font(Theme.Typo.display(18, .bold))
                .foregroundStyle(Theme.Palette.text)
            Text("No clear coachable issues on this run — or the analysis is still loading.")
                .font(Theme.Typo.body(13))
                .foregroundStyle(Theme.Palette.muted)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, Theme.Space.xl)
        .lcCard(padding: Theme.Space.lg)
        .padding(.top, Theme.Space.xl)
    }
}

// MARK: - Progress trends

struct ProgressChartView: View {
    @ObservedObject var vm: CoachingViewModel
    let trackId: UUID?
    let userId: String?

    private var trends: [CornerTrend] { vm.progress(forTrack: trackId, userId: userId, metric: .minSpeed) }

    var body: some View {
        ZStack {
            Theme.Palette.ink.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Space.md) {
                    if trends.isEmpty {
                        emptyState
                    } else {
                        ForEach(Array(trends.enumerated()), id: \.offset) { _, t in
                            trendCard(t)
                        }
                    }
                }
                .padding(Theme.Space.md)
            }
        }
        .navigationTitle("Progress")
        .navigationBarTitleDisplayMode(.inline)
    }

    // Per-corner sparkline card: latest min speed, an improving/regressing pill, and a
    // gain/loss-tinted trace with a gradient fill and a head cursor at the newest session.
    private func trendCard(_ t: CornerTrend) -> some View {
        let tint = t.improving ? Theme.Palette.gain : Theme.Palette.loss
        return VStack(alignment: .leading, spacing: Theme.Space.sm) {
            Text("Turn \(t.cornerIndex + 1) · min speed · last \(t.values.count)")
                .microlabel()
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                if let last = t.values.last {
                    Text(String(format: "%.0f", last * 3.6))
                        .font(Theme.Typo.mono(22, .bold))
                        .foregroundStyle(Theme.Palette.text)
                    Text("km/h")
                        .font(Theme.Typo.body(11))
                        .foregroundStyle(Theme.Palette.muted)
                }
                Spacer(minLength: Theme.Space.sm)
                Pill(text: t.improving ? "IMPROVING" : "REGRESSING", kind: t.improving ? .gain : .loss)
            }
            Chart {
                ForEach(Array(t.values.enumerated()), id: \.offset) { i, v in
                    AreaMark(x: .value("Session", i), y: .value("km/h", v * 3.6))
                        .interpolationMethod(.catmullRom)
                        .foregroundStyle(LinearGradient(colors: [tint.opacity(0.24), tint.opacity(0)],
                                                        startPoint: .top, endPoint: .bottom))
                    LineMark(x: .value("Session", i), y: .value("km/h", v * 3.6))
                        .interpolationMethod(.catmullRom)
                        .lineStyle(StrokeStyle(lineWidth: 2.6, lineCap: .round))
                        .foregroundStyle(tint)
                }
                if let lastIdx = t.values.indices.last {
                    PointMark(x: .value("Session", lastIdx), y: .value("km/h", t.values[lastIdx] * 3.6))
                        .symbolSize(70)
                        .foregroundStyle(tint)
                }
            }
            .chartXAxis(.hidden)
            .chartYAxis(.hidden)
            .frame(height: 64)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .lcCard(padding: Theme.Space.md)
    }

    private var emptyState: some View {
        VStack(spacing: Theme.Space.sm) {
            Image(systemName: "chart.line.uptrend.xyaxis")
                .font(.system(size: 34))
                .foregroundStyle(Theme.Palette.muted)
            Text("Not enough history")
                .font(Theme.Typo.display(18, .bold))
                .foregroundStyle(Theme.Palette.text)
            Text("Record this track a few more times to see per-corner trends.")
                .font(Theme.Typo.body(13))
                .foregroundStyle(Theme.Palette.muted)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, Theme.Space.xl)
        .lcCard(padding: Theme.Space.lg)
        .padding(.top, Theme.Space.xl)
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
                VStack(alignment: .leading, spacing: Theme.Space.sm) {
                    Text("From last session").eyebrow()
                    ForEach(Array(tips.prefix(2).enumerated()), id: \.offset) { _, tip in
                        HStack(alignment: .top, spacing: Theme.Space.xs) {
                            Image(systemName: "quote.bubble.fill")
                                .font(Theme.Typo.body(12))
                                .foregroundStyle(Theme.Palette.accent)
                            Text(tip.headline)
                                .font(Theme.Typo.body(13))
                                .foregroundStyle(Theme.Palette.text)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .padding(Theme.Space.md)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).fill(Theme.Palette.carbon))
                .overlay(alignment: .leading) {
                    Rectangle().fill(Theme.Palette.accent).frame(width: 3)
                }
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).strokeBorder(Theme.Palette.hairline, lineWidth: 1))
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
