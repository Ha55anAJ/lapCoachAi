// HomeView.swift
// LapCoachAI - Home tab showing saved sessions and quick stats

import SwiftUI
import SwiftData
import Combine

struct HomeView: View {
    @Environment(\.modelContext) private var modelContext
    @EnvironmentObject private var authViewModel: AuthViewModel
    @EnvironmentObject private var sessionViewModel: SessionViewModel
    
    @Query(sort: \LapSession.date, order: .reverse) private var sessions: [LapSession]
    
    private var bestOverallLapTime: String {
        let allLaps = sessions.flatMap { $0.lapData }
        guard let bestLap = allLaps.min(by: { $0.lapTime < $1.lapTime }) else {
            return "--:--"
        }
        return bestLap.formattedLapTime
    }
    
    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
                // Welcome Header
                VStack(spacing: 8) {
                    Image(systemName: "flag.checkered.circle.fill")
                        .font(.system(size: 60))
                        .foregroundStyle(Color.racingBlue)
                    
                    Text("LapCoachAI")
                        .font(.title)
                        .fontWeight(.bold)
                    
                    if let email = authViewModel.userEmail {
                        Text(email)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    } else if authViewModel.isAnonymous {
                        Text("Guest User")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.top, 20)
                
                // Quick Stats
                VStack(alignment: .leading, spacing: 12) {
                    Text("Quick Stats")
                        .font(.headline)
                        .padding(.horizontal)
                    
                    HStack(spacing: 16) {
                        StatCard(
                            title: "Sessions",
                            value: "\(sessions.count)",
                            icon: "timer",
                            color: .racingBlue
                        )
                        
                        StatCard(
                            title: "Best Lap",
                            value: bestOverallLapTime,
                            icon: "trophy.fill",
                            color: .racingGreen
                        )
                    }
                    .padding(.horizontal)
                }
                
                // Recent Sessions Section
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("Recent Sessions")
                            .font(.headline)
                        
                        Spacer()
                        
                        if !sessions.isEmpty {
                            NavigationLink("See All") {
                                AllSessionsView()
                            }
                            .font(.subheadline)
                        }
                    }
                    .padding(.horizontal)
                    
                    if sessions.isEmpty {
                        ContentUnavailableView(
                            "No Sessions Yet",
                            systemImage: "timer",
                            description: Text("Start recording your first session in the Record tab")
                        )
                        .frame(height: 200)
                    } else {
                        ForEach(sessions.prefix(5)) { session in
                            NavigationLink(destination: SessionDetailView(session: session)) {
                                SessionRowView(session: session)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(.top, 20)
                
                Spacer()
            }
        }
        .navigationTitle("Home")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("Sign Out", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) {
                        Task {
                            await authViewModel.signOut()
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
    }
}

// MARK: - Stat Card Component
struct StatCard: View {
    let title: String
    let value: String
    let icon: String
    var color: Color = .accentColor
    
    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: icon)
                .font(.title2)
                .foregroundStyle(color)
            
            Text(value)
                .font(.title2)
                .fontWeight(.bold)
            
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding()
        .background(Color.cardBackground)
        .cornerRadius(12)
    }
}

// MARK: - Session Row
struct SessionRowView: View {
    let session: LapSession
    
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(session.trackName)
                        .font(.headline)
                    Text(session.date.formattedString())
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                
                Spacer()
                
                VStack(alignment: .trailing, spacing: 4) {
                    Text(session.formattedBestLapTime)
                        .font(.headline)
                        .foregroundStyle(Color.fastLap)
                    Text("\(session.totalLaps) laps")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding()
        .background(Color.cardBackground)
        .cornerRadius(12)
        .padding(.horizontal)
    }
}

// MARK: - Session Detail View
struct SessionDetailView: View {
    let session: LapSession
    
    var body: some View {
        List {
            Section("Session Info") {
                LabeledContent("Track", value: session.trackName)
                LabeledContent("Date", value: session.date.formattedString())
                LabeledContent("Total Laps", value: "\(session.totalLaps)")
                LabeledContent("Total Time", value: session.formattedTotalTime)
                LabeledContent("Avg Speed", value: session.averageSpeed.formattedSpeedKmh())
            }
            
            Section("Performance") {
                LabeledContent("Best Lap", value: session.formattedBestLapTime)
                if !session.lapData.isEmpty {
                    let avgLapTime = session.totalTime / Double(session.totalLaps)
                    LabeledContent("Avg Lap Time", value: avgLapTime.formattedTime())
                }
            }
            
            if !session.lapData.isEmpty {
                Section("Laps") {
                    ForEach(session.lapData.sorted(by: { $0.lapNumber < $1.lapNumber })) { lap in
                        HStack {
                            Text("Lap \(lap.lapNumber)")
                            Spacer()
                            VStack(alignment: .trailing, spacing: 2) {
                                Text(lap.formattedLapTime)
                                    .foregroundStyle(lap.lapTime == session.bestLapTime ? Color.fastLap : .primary)
                                Text("\(lap.avgSpeed.formattedSpeedKmh())")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("Session Details")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - All Sessions View
struct AllSessionsView: View {
    @Query(sort: \LapSession.date, order: .reverse) private var sessions: [LapSession]
    
    var body: some View {
        List {
            ForEach(sessions) { session in
                NavigationLink(destination: SessionDetailView(session: session)) {
                    SessionRowView(session: session)
                }
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            }
        }
        .navigationTitle("All Sessions")
        .navigationBarTitleDisplayMode(.inline)
    }
}
//
//#Preview {
//    NavigationStack {
//        HomeView()
//    }
//    .environmentObject(AuthViewModel())
//    .environmentObject(SessionViewModel())
//    .modelContainer(for: [LapSession.self, LapData.self], inMemory: true)
//}
