// LeaderboardView.swift
// LapCoachAI - Placeholder leaderboard view with mock data

import SwiftUI
import SwiftData

struct LeaderboardView: View {
    @Query(sort: \LapSession.bestLapTime, order: .forward) private var sessions: [LapSession]

    var topSessions: [LapSession] {
        sessions.filter { $0.bestLapTime > 0 }.prefix(10).map { $0 }
    }

    var body: some View {
        List {
            if topSessions.isEmpty {
                emptyState
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: Theme.Space.xl, leading: 16, bottom: 0, trailing: 16))
            } else {
                Section {
                    ForEach(Array(topSessions.enumerated()), id: \.element.id) { index, session in
                        LeaderboardRow(
                            rank: index + 1,
                            session: session
                        )
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                        .listRowInsets(EdgeInsets(top: 5, leading: 16, bottom: 5, trailing: 16))
                    }
                } header: {
                    Text("Top 10 Best Laps")
                        .eyebrow()
                        .textCase(nil)
                        .padding(.top, Theme.Space.xs)
                }

                // Track-specific leaderboards
                let trackGroups = Dictionary(grouping: sessions.filter { $0.bestLapTime > 0 }) { $0.trackName }
                ForEach(trackGroups.keys.sorted(), id: \.self) { trackName in
                    if let trackSessions = trackGroups[trackName], trackSessions.count > 1 {
                        Section {
                            ForEach(Array(trackSessions.prefix(5).enumerated()), id: \.element.id) { index, session in
                                HStack(spacing: Theme.Space.md) {
                                    Text("#\(index + 1)")
                                        .font(Theme.Typo.mono(12, .bold))
                                        .foregroundStyle(index == 0 ? Theme.Palette.accent : Theme.Palette.muted)
                                        .frame(width: 30)

                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(session.date.shortFormattedString())
                                            .font(Theme.Typo.body(13, .medium))
                                            .foregroundStyle(Theme.Palette.text)
                                        Text("\(session.totalLaps) laps")
                                            .font(Theme.Typo.mono(10))
                                            .foregroundStyle(Theme.Palette.muted)
                                    }

                                    Spacer()

                                    Text(session.formattedBestLapTime)
                                        .font(Theme.Typo.mono(15, .semibold))
                                        .foregroundStyle(index == 0 ? Theme.Palette.accent : Theme.Palette.text)
                                }
                                .lcCard(padding: 11)
                                .listRowBackground(Color.clear)
                                .listRowSeparator(.hidden)
                                .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
                            }
                        } header: {
                            Text(trackName)
                                .microlabel()
                                .textCase(nil)
                                .padding(.top, Theme.Space.xs)
                        }
                    }
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(Theme.Palette.ink)
        .navigationTitle("Leaderboard")
    }

    // MARK: - Empty state
    private var emptyState: some View {
        VStack(spacing: Theme.Space.md) {
            Image(systemName: "trophy")
                .font(.system(size: 34, weight: .semibold))
                .foregroundStyle(Theme.Palette.accent)
            Text("No Lap Times Yet")
                .font(Theme.Typo.display(18, .bold))
                .foregroundStyle(Theme.Palette.text)
            Text("Complete some sessions to see your best lap times here")
                .font(Theme.Typo.body(13))
                .foregroundStyle(Theme.Palette.muted)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, Theme.Space.xl)
        .lcCard(padding: Theme.Space.lg)
    }
}

// MARK: - Leaderboard Row
struct LeaderboardRow: View {
    let rank: Int
    let session: LapSession

    var body: some View {
        HStack(spacing: Theme.Space.md) {
            // Rank badge
            Text("\(rank)")
                .font(Theme.Typo.mono(15, .bold))
                .foregroundStyle(rankForeground)
                .frame(width: 42, height: 42)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(rankFill))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(rank == 1 ? Color.clear : Theme.Palette.hairline, lineWidth: 1)
                )
                .shadow(color: rank == 1 ? Theme.Palette.accent.opacity(0.35) : .clear, radius: 8, y: 4)

            VStack(alignment: .leading, spacing: 3) {
                Text(session.trackName)
                    .font(Theme.Typo.display(15, .semibold))
                    .foregroundStyle(Theme.Palette.text)
                HStack(spacing: Theme.Space.xs) {
                    Text(session.date.shortFormattedString())
                        .font(Theme.Typo.body(11))
                        .foregroundStyle(Theme.Palette.muted)
                    if rank == 1 {
                        Pill(text: "FASTEST", kind: .gain)
                    }
                }
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 3) {
                Text(session.formattedBestLapTime)
                    .font(Theme.Typo.mono(18, .bold))
                    .foregroundStyle(rank == 1 ? Theme.Palette.accent : Theme.Palette.text)
                Text("\(session.totalLaps) laps")
                    .font(Theme.Typo.mono(10))
                    .foregroundStyle(Theme.Palette.muted)
            }
        }
        .lcCard()
    }

    private var rankFill: AnyShapeStyle {
        switch rank {
        case 1: return AnyShapeStyle(Theme.Gradients.accent)
        case 3: return AnyShapeStyle(Theme.Palette.warn.opacity(0.16))
        default: return AnyShapeStyle(Theme.Palette.elevated)
        }
    }

    private var rankForeground: Color {
        switch rank {
        case 1: return Theme.Palette.accentInk
        case 2: return Theme.Palette.text
        case 3: return Theme.Palette.warn
        default: return Theme.Palette.muted
        }
    }
}

#Preview {
    NavigationStack {
        LeaderboardView()
    }
    .modelContainer(PersistenceController.preview)
}
