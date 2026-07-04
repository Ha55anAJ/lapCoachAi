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
import FirebaseAuth

class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        
        return true
    }
}

@main
struct lapCoachAiApp: App {
    @StateObject private var authViewModel = AuthViewModel()
    @StateObject private var sessionViewModel = SessionViewModel()
    
    @UIApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    
    private static var recoveryRan = false

    init() {
        _ = FirebaseManager.shared
    }
    
    var body: some Scene {
        WindowGroup {
            RootRouterView()
                .environmentObject(authViewModel)
                .environmentObject(sessionViewModel)
                .onOpenURL { url in
                    handleIncomingLink(url)
                }
                .task {
                    guard !Self.recoveryRan else { return }
                    Self.recoveryRan = true
                    let container = PersistenceController.shared.container
                    let recovery = SessionRecoveryService(
                        sessionStore: SessionStore(modelContainer: container),
                        trackStore: TrackStore(context: container.mainContext),
                        telemetryDirectory: SessionStore.telemetryDirectory())
                    await recovery.recover()
                }
        }
        .modelContainer(PersistenceController.shared.container)
    }
    
    // MARK: - Deep Link Handler
    private func handleIncomingLink(_ url: URL) {
        let link = url.absoluteString
        
        // Check if this is a Firebase email sign-in link
        if Auth.auth().isSignIn(withEmailLink: link) {
            Task {
                await authViewModel.signInWithEmailLink(link)
            }
        }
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
    @State private var selectedTab: Tab = .dash

    enum Tab: Hashable {
        case dash, tracks, record, garage, profile
    }

    var body: some View {
        TabView(selection: $selectedTab) {
            NavigationStack {
                HomeView()
            }
            .tag(Tab.dash)
            .tabItem {
                Label("Dash", systemImage: "squares.leading.rectangle")
            }

            NavigationStack {
                LeaderboardView()
            }
            .tag(Tab.tracks)
            .tabItem {
                Label("Tracks", systemImage: "map")
            }

            NavigationStack {
                RecordSessionView()
            }
            .tag(Tab.record)
            .tabItem {
                Label("", systemImage: "plus")
            }

            NavigationStack {
                // Placeholder: reuse leaderboard for now until GarageView exists
                LeaderboardView()
                    .navigationTitle("Garage")
            }
            .tag(Tab.garage)
            .tabItem {
                Label("Garage", systemImage: "house.lodge")
            }

            NavigationStack {
                // Placeholder profile screen using existing auth actions
                ProfilePlaceholderView()
            }
            .tag(Tab.profile)
            .tabItem {
                Label("Profile", systemImage: "person")
            }
        }
        .tint(.racingRed)
    }
}

// MARK: - Profile Placeholder
private struct ProfilePlaceholderView: View {
    @EnvironmentObject private var authViewModel: AuthViewModel

    var body: some View {
        List {
            Section("Account") {
                if let email = authViewModel.userEmail {
                    LabeledContent("Email", value: email)
                }
                LabeledContent("Mode", value: authViewModel.isAnonymous ? "Guest" : "Authenticated")
            }

            Section {
                if !authViewModel.isAnonymous {
                    NavigationLink(destination: ChangePasswordView()) {
                        Label("Change Password", systemImage: "lock.rotation")
                    }
                }

                Button(role: .destructive) {
                    Task { await authViewModel.signOut() }
                } label: {
                    Label("Sign Out", systemImage: "rectangle.portrait.and.arrow.right")
                }
            }
        }
        .navigationTitle("Profile")
    }
}
