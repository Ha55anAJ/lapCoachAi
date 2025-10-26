//
//  lapCoachAiApp.swift
//  LapCoachAI
//
//  Main app entry with TabView navigation
//  Routes to AuthView if not logged in, or MainTabView if authenticated
//  Firebase initialization handled by FirebaseManager singleton
//

import SwiftUI
import SwiftData
import Combine
import FirebaseCore

class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        FirebaseApp.configure()
        return true
    }
}

@main
struct lapCoachAiApp: App {
    @StateObject private var authViewModel = AuthViewModel()
    @StateObject private var sessionViewModel = SessionViewModel()
    
    @UIApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    
    init() {
        _ = FirebaseManager.shared
    }
    
    var body: some Scene {
        WindowGroup {
            RootRouterView()
                .environmentObject(authViewModel)
                .environmentObject(sessionViewModel)
        }
        .modelContainer(PersistenceController.shared.container)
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
        }
    }
}
