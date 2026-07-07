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
    @StateObject private var sessionViewModel = SessionViewModel.shared   // shared with the CarPlay scene
    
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
                Label("Dash", systemImage: "square.grid.2x2")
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
                Label("Record", systemImage: "plus.circle.fill")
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
                Label("Profile", systemImage: "person.crop.circle")
            }
        }
        .tint(Theme.Palette.accent)
    }
}

// MARK: - Profile Placeholder
private struct ProfilePlaceholderView: View {
    @EnvironmentObject private var authViewModel: AuthViewModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.md) {

                // Identity — avatar, email, auth-state pill
                HStack(spacing: Theme.Space.md) {
                    BrandMark(size: 46)

                    VStack(alignment: .leading, spacing: 3) {
                        Text(authViewModel.userEmail ?? "Guest rider")
                            .font(Theme.Typo.body(15, .semibold))
                            .foregroundStyle(Theme.Palette.text)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Text(authViewModel.isAnonymous ? "Riding as guest" : "Signed in")
                            .font(Theme.Typo.body(11.5))
                            .foregroundStyle(Theme.Palette.muted)
                    }

                    Spacer(minLength: Theme.Space.sm)

                    Pill(text: authViewModel.isAnonymous ? "GUEST" : "AUTHED",
                         kind: authViewModel.isAnonymous ? .warn : .live)
                }
                .lcCard(padding: Theme.Space.md)

                // Units
                Text("Units")
                    .microlabel()
                    .padding(.top, Theme.Space.xs)

                HStack {
                    Text("Speed")
                        .font(Theme.Typo.body(13))
                        .foregroundStyle(Theme.Palette.text)
                    Spacer()
                    Pill(text: "KM/H", kind: .neutral)
                }
                .lcCard(padding: Theme.Space.md)

                // Account
                Text("Account")
                    .microlabel()
                    .padding(.top, Theme.Space.xs)

                VStack(spacing: 0) {
                    if !authViewModel.isAnonymous {
                        NavigationLink(destination: ChangePasswordView()) {
                            HStack(spacing: Theme.Space.sm) {
                                Image(systemName: "lock.rotation")
                                    .font(Theme.Typo.body(14, .semibold))
                                    .foregroundStyle(Theme.Palette.accent)
                                Text("Change Password")
                                    .font(Theme.Typo.body(13))
                                    .foregroundStyle(Theme.Palette.text)
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(Theme.Typo.body(12, .semibold))
                                    .foregroundStyle(Theme.Palette.faint)
                            }
                            .padding(.vertical, Theme.Space.sm)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    } else {
                        HStack {
                            Text("Guest sessions stay on this device.")
                                .font(Theme.Typo.body(12.5))
                                .foregroundStyle(Theme.Palette.muted)
                            Spacer(minLength: 0)
                        }
                        .padding(.vertical, Theme.Space.sm)
                    }
                }
                .padding(.horizontal, Theme.Space.md)
                .background(
                    RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                        .fill(Theme.Palette.carbon)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                        .strokeBorder(Theme.Palette.hairline, lineWidth: 1)
                )

                // Sign out — destructive
                Button(role: .destructive) {
                    Task { await authViewModel.signOut() }
                } label: {
                    HStack(spacing: Theme.Space.sm) {
                        Image(systemName: "rectangle.portrait.and.arrow.right")
                        Text("Sign Out")
                    }
                    .font(Theme.Typo.display(15, .semibold))
                    .foregroundStyle(Theme.Palette.loss)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, Theme.Space.md)
                    .background(
                        RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous)
                            .fill(Theme.Palette.carbon)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous)
                            .strokeBorder(Theme.Palette.loss.opacity(0.35), lineWidth: 1)
                    )
                }
                .padding(.top, Theme.Space.xs)
            }
            .padding(Theme.Space.lg)
        }
        .background(Theme.Palette.ink)
        .navigationTitle("Profile")
    }
}
