//
//  lapCoachAiApp.swift
//  lapCoachAi
//
//  Created by Hassan on 24/10/2025.
//

import SwiftUI
import SwiftData

@main
struct lapCoachAiApp: App {
    var sharedModelContainer: ModelContainer = {
        let schema = Schema([
            Item.self,
        ])
        let modelConfiguration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: false)

        do {
            return try ModelContainer(for: schema, configurations: [modelConfiguration])
        } catch {
            fatalError("Could not create ModelContainer: \(error)")
        }
    }()

    var body: some Scene {
        WindowGroup {
<<<<<<< Updated upstream
            ContentView()
=======
            RootRouterView()
                .environmentObject(authViewModel)
                .environmentObject(sessionViewModel)
        }
        .modelContainer(for: [LapSession.self, LapData.self])
    }
}

// MARK: - Root Router
/// RootRouterView decides which high-level screen to show based on auth state
private struct RootRouterView: View {
    @EnvironmentObject private var authViewModel: AuthViewModel
    
    var body: some View {
        Group {
            if authViewModel.isAuthenticated {
                MainTabView()
            } else {
                AuthView()
            }
        }
    }
}

// MARK: - Main Tab View
/// Main authenticated view with tabs: Home, Record, Leaderboard
struct MainTabView: View {
    var body: some View {
        TabView {
            NavigationStack {
                HomeView()
            }
            .tabItem {
                Label("Home", systemImage: "house.fill")
            }
            
            NavigationStack {
                RecordSessionView()
            }
            .tabItem {
                Label("Record", systemImage: "record.circle")
            }
            
            NavigationStack {
                LeaderboardView()
            }
            .tabItem {
                Label("Leaderboard", systemImage: "list.number")
            }
>>>>>>> Stashed changes
        }
        .modelContainer(sharedModelContainer)
    }
}
