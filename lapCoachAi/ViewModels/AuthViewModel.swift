// AuthViewModel.swift
// LapCoachAI - Observable authentication state using FirebaseManager

import Foundation
import Combine
import FirebaseAuth

@MainActor
final class AuthViewModel: ObservableObject {
    @Published private(set) var isAuthenticated: Bool = false
    @Published private(set) var currentUser: User?
    @Published var errorMessage: String?
    @Published var isLoading: Bool = false
    
    private var cancellables = Set<AnyCancellable>()
    
    // Computed properties for UI
    var userEmail: String? {
        currentUser?.email
    }
    
    var isAnonymous: Bool {
        currentUser?.isAnonymous ?? false
    }
    
    init() {
        // Subscribe to FirebaseManager's published auth state
        FirebaseManager.shared.$isAuthenticated
            .receive(on: DispatchQueue.main)
            .assign(to: &$isAuthenticated)
        
        FirebaseManager.shared.$currentUser
            .receive(on: DispatchQueue.main)
            .assign(to: &$currentUser)
    }
    
    // MARK: - Authentication Methods
    
    func signIn(email: String, password: String) async {
        guard !email.isEmpty, !password.isEmpty else {
            errorMessage = "Please enter both email and password"
            return
        }
        
        guard email.isValidEmail else {
            errorMessage = "Please enter a valid email address"
            return
        }
        
        isLoading = true
        errorMessage = nil
        
        do {
            try await FirebaseManager.shared.signIn(email: email, password: password)
        } catch {
            errorMessage = error.localizedDescription
        }
        
        isLoading = false
    }
    
    func signUp(email: String, password: String) async {
        guard !email.isEmpty, !password.isEmpty else {
            errorMessage = "Please enter both email and password"
            return
        }
        
        guard email.isValidEmail else {
            errorMessage = "Please enter a valid email address"
            return
        }
        
        guard password.count >= 6 else {
            errorMessage = "Password must be at least 6 characters"
            return
        }
        
        isLoading = true
        errorMessage = nil
        
        do {
            try await FirebaseManager.shared.signUp(email: email, password: password)
        } catch {
            errorMessage = error.localizedDescription
        }
        
        isLoading = false
    }
    
    func signInAnonymously() async {
        isLoading = true
        errorMessage = nil
        
        do {
            try await FirebaseManager.shared.signInAnonymously()
        } catch {
            errorMessage = error.localizedDescription
        }
        
        isLoading = false
    }
    
    func signOut() async {
        isLoading = true
        errorMessage = nil
        
        do {
            try await FirebaseManager.shared.signOut()
        } catch {
            errorMessage = error.localizedDescription
        }
        
        isLoading = false
    }
    
    // MARK: - Password Management
    
    /// Changes the current user's password
    /// - Parameters:
    ///   - currentPassword: User's current password for re-authentication
    ///   - newPassword: New password to set
    func changePassword(currentPassword: String, newPassword: String) async {
        guard let user = Auth.auth().currentUser,
              let email = user.email else {
            errorMessage = "No authenticated user found"
            return
        }
        
        isLoading = true
        errorMessage = nil
        
        do {
            // Step 1: Re-authenticate user with current password (Firebase security requirement)
            let credential = EmailAuthProvider.credential(withEmail: email, password: currentPassword)
            try await user.reauthenticate(with: credential)
            
            // Step 2: Update to new password
            try await user.updatePassword(to: newPassword)
            
            // Success
            errorMessage = nil
            isLoading = false
        } catch {
            isLoading = false
            
            // Handle specific Firebase errors
            let nsError = error as NSError
            switch nsError.code {
            case AuthErrorCode.wrongPassword.rawValue:
                errorMessage = "Current password is incorrect"
            case AuthErrorCode.weakPassword.rawValue:
                errorMessage = "New password is too weak. Use at least 6 characters"
            case AuthErrorCode.requiresRecentLogin.rawValue:
                errorMessage = "Please sign out and sign in again before changing password"
            default:
                errorMessage = error.localizedDescription
            }
        }
    }
    
    /// Sends a password reset email to the user's email address
    func sendPasswordResetEmail(email: String) async {
        isLoading = true
        errorMessage = nil
        
        do {
            try await Auth.auth().sendPasswordReset(withEmail: email)
            errorMessage = nil
            isLoading = false
        } catch {
            isLoading = false
            errorMessage = "Failed to send reset email: \(error.localizedDescription)"
        }
    }
    
    // MARK: - Email Link Authentication (Passwordless)
    
    /// Sends a sign-in link to the user's email for passwordless authentication
    /// - Parameter email: User's email address
    func sendSignInLink(to email: String) async {
        guard !email.isEmpty else {
            errorMessage = "Please enter your email address"
            return
        }
        
        guard email.isValidEmail else {
            errorMessage = "Please enter a valid email address"
            return
        }
        
        isLoading = true
        errorMessage = nil
        
        // Configure ActionCodeSettings
        let actionCodeSettings = ActionCodeSettings()
        actionCodeSettings.url = URL(string: "https://lapcoach-ai.firebaseapp.com/finishSignUp?email=\(email)")
        actionCodeSettings.handleCodeInApp = true
        actionCodeSettings.setIOSBundleID(Bundle.main.bundleIdentifier ?? "com.lapCoachAI.app")
        
        do {
            try await Auth.auth().sendSignInLink(toEmail: email, actionCodeSettings: actionCodeSettings)
            
            // Save email locally to complete sign-in later
            UserDefaults.standard.set(email, forKey: "EmailForSignIn")
            
            isLoading = false
            errorMessage = nil
        } catch {
            isLoading = false
            errorMessage = "Failed to send sign-in link: \(error.localizedDescription)"
        }
    }
    
    /// Completes the sign-in process using the email link
    /// - Parameter link: The sign-in link from the email
    func signInWithEmailLink(_ link: String) async {
        // Retrieve the saved email
        guard let email = UserDefaults.standard.string(forKey: "EmailForSignIn") else {
            errorMessage = "Email not found. Please try signing in again."
            return
        }
        
        // Verify this is a sign-in link
        guard Auth.auth().isSignIn(withEmailLink: link) else {
            errorMessage = "Invalid sign-in link"
            return
        }
        
        isLoading = true
        errorMessage = nil
        
        do {
            try await Auth.auth().signIn(withEmail: email, link: link)
            
            // Clear the saved email
            UserDefaults.standard.removeObject(forKey: "EmailForSignIn")
            
            isLoading = false
            errorMessage = nil
        } catch {
            isLoading = false
            errorMessage = "Failed to sign in: \(error.localizedDescription)"
        }
    }
    
    /// Checks if there's a pending email link sign-in
    var hasPendingEmailLinkSignIn: Bool {
        return UserDefaults.standard.string(forKey: "EmailForSignIn") != nil
    }
}
