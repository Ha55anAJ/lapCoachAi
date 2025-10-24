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
                ContentUnavailableView(
                    "No Lap Times Yet",
                    systemImage: "trophy",
                    description: Text("Complete some sessions to see your best lap times here")
                )
            } else {
                Section("Top 10 Best Laps") {
                    ForEach(Array(topSessions.enumerated()), id: \.element.id) { index, session in
                        LeaderboardRow(
                            rank: index + 1,
                            session: session
                        )
                    }
                }
                
                // Track-specific leaderboards
                let trackGroups = Dictionary(grouping: sessions.filter { $0.bestLapTime > 0 }) { $0.trackName }
                ForEach(trackGroups.keys.sorted(), id: \.self) { trackName in
                    if let trackSessions = trackGroups[trackName], trackSessions.count > 1 {
                        Section(trackName) {
                            ForEach(Array(trackSessions.prefix(5).enumerated()), id: \.element.id) { index, session in
                                HStack {
                                    Text("#\(index + 1)")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .frame(width: 30)
                                    
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(session.date.shortFormattedString())
                                            .font(.subheadline)
                                        Text("\(session.totalLaps) laps")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                    
                                    Spacer()
                                    
                                    Text(session.formattedBestLapTime)
                                        .font(.headline)
                                        .foregroundStyle(Color.fastLap)
                                }
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("Leaderboard")
    }
}

// MARK: - Leaderboard Row
struct LeaderboardRow: View {
    let rank: Int
    let session: LapSession
    
    var body: some View {
        HStack(spacing: 12) {
            // Rank badge
            ZStack {
                Circle()
                    .fill(rankColor)
                    .frame(width: 40, height: 40)
                Text("\(rank)")
                    .font(.headline)
                    .foregroundStyle(.white)
            }
            
            VStack(alignment: .leading, spacing: 4) {
                Text(session.trackName)
                    .font(.headline)
                Text(session.date.shortFormattedString())
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            
            Spacer()
            
            VStack(alignment: .trailing, spacing: 2) {
                Text(session.formattedBestLapTime)
                    .font(.title3)
                    .fontWeight(.semibold)
                    .foregroundStyle(Color.fastLap)
                Text("\(session.totalLaps) laps")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }
    
    private var rankColor: Color {
        switch rank {
        case 1: return Color.racingYellow
        case 2: return Color.gray
        case 3: return Color.racingOrange
        default: return Color.racingBlue
        }
    }
}

#Preview {
    NavigationStack {
        LeaderboardView()
    }
    .modelContainer(PersistenceController.preview)
}
