// FirebaseManager.swift
// LapCoachAI - Singleton to manage Firebase initialization and authentication
// Responsibilities:
// - Initialize FirebaseApp
// - Provide Auth functions: signIn, signUp, signOut, signInAnonymously
// - Observe auth state changes and notify via Combine publishers

import Foundation
import FirebaseCore
import FirebaseAuth
import Combine

@MainActor
final class FirebaseManager: ObservableObject {
    static let shared = FirebaseManager()
    
    // Published auth state for observation
    @Published private(set) var currentUser: User?
    @Published private(set) var isAuthenticated: Bool = false
    
    private var authStateHandle: AuthStateDidChangeListenerHandle?
    
    private init() {
        // Initialize Firebase
        if FirebaseApp.app() == nil {
            FirebaseApp.configure()
        }
        
        // Set up auth state listener
        observeAuthState()
    }
    
    deinit {
        if let handle = authStateHandle {
            Auth.auth().removeStateDidChangeListener(handle)
        }
    }
    
    // MARK: - Auth State Observation
    
    /// Observes Firebase auth state changes and updates published properties
    private func observeAuthState() {
        authStateHandle = Auth.auth().addStateDidChangeListener { [weak self] _, user in
            guard let self = self else { return }
            Task { @MainActor in
                self.currentUser = user
                self.isAuthenticated = (user != nil)
            }
        }
        
        // Set initial state
        currentUser = Auth.auth().currentUser
        isAuthenticated = (currentUser != nil)
    }
    
    // MARK: - Authentication Functions
    
    /// Sign in with email and password
    /// - Parameters:
    ///   - email: User's email address
    ///   - password: User's password
    /// - Returns: AuthDataResult on success
    /// - Throws: Firebase authentication error
    func signIn(email: String, password: String) async throws -> AuthDataResult {
        let result = try await Auth.auth().signIn(withEmail: email, password: password)
        return result
    }
    
    /// Sign up with email and password
    /// - Parameters:
    ///   - email: User's email address
    ///   - password: User's password
    /// - Returns: AuthDataResult on success
    /// - Throws: Firebase authentication error
    func signUp(email: String, password: String) async throws -> AuthDataResult {
        let result = try await Auth.auth().createUser(withEmail: email, password: password)
        return result
    }
    
    /// Sign in anonymously
    /// - Returns: AuthDataResult on success
    /// - Throws: Firebase authentication error
    func signInAnonymously() async throws -> AuthDataResult {
        let result = try await Auth.auth().signInAnonymously()
        return result
    }
    
    /// Sign out the current user
    /// - Throws: Firebase authentication error
    func signOut() throws {
        try Auth.auth().signOut()
    }
    
    // MARK: - User Info
    
    /// Get current user ID
    var userId: String? {
        currentUser?.uid
    }
    
    /// Get current user email
    var userEmail: String? {
        currentUser?.email
    }
    
    /// Check if current user is anonymous
    var isAnonymous: Bool {
        currentUser?.isAnonymous ?? false
    }
}
