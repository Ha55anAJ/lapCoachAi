// EmailLinkSignInView.swift
// View for sending passwordless sign-in link via email

import SwiftUI

struct EmailLinkSignInView: View {
    @EnvironmentObject private var authViewModel: AuthViewModel
    @Environment(\.dismiss) private var dismiss
    @Binding var linkSent: Bool
    
    @State private var email = ""
    @FocusState private var isEmailFocused: Bool
    
    var body: some View {
        NavigationStack {
            ZStack {
                // Background gradient
                LinearGradient(
                    colors: [Color.primaryGradientStart, Color.primaryGradientEnd],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                .ignoresSafeArea()
                
                ScrollView {
                    VStack(spacing: 32) {
                        Spacer(minLength: 40)
                        
                        // Icon
                        VStack(spacing: 16) {
                            ZStack {
                                Circle()
                                    .fill(Color.white.opacity(0.2))
                                    .frame(width: 120, height: 120)
                                
                                Image(systemName: "envelope.badge.fill")
                                    .font(.system(size: 60))
                                    .foregroundStyle(.white)
                            }
                            
                            Text("Sign In with Email Link")
                                .font(.title2)
                                .fontWeight(.bold)
                                .foregroundStyle(.white)
                            
                            Text("We'll send you a magic link to sign in without a password")
                                .font(.subheadline)
                                .foregroundStyle(.white.opacity(0.9))
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 32)
                        }
                        .padding(.top, 20)
                        
                        // Email Input
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Email Address")
                                .font(.subheadline)
                                .fontWeight(.medium)
                                .foregroundStyle(.white)
                            
                            HStack {
                                Image(systemName: "envelope.fill")
                                    .foregroundStyle(.white.opacity(0.7))
                                
                                TextField("your.email@example.com", text: $email)
                                    .textContentType(.emailAddress)
                                    .keyboardType(.emailAddress)
                                    .autocapitalization(.none)
                                    .focused($isEmailFocused)
                                    .submitLabel(.send)
                                    .onSubmit { sendLink() }
                            }
                            .padding()
                            .background(Color.white.opacity(0.2))
                            .cornerRadius(12)
                        }
                        .padding(.horizontal, 32)
                        
                        // How it Works
                        VStack(alignment: .leading, spacing: 16) {
                            Text("How it works:")
                                .font(.subheadline)
                                .fontWeight(.semibold)
                                .foregroundStyle(.white)
                            
                            VStack(alignment: .leading, spacing: 12) {
                                HowItWorksRow(
                                    number: "1",
                                    text: "Enter your email address"
                                )
                                
                                HowItWorksRow(
                                    number: "2",
                                    text: "Check your email for the magic link"
                                )
                                
                                HowItWorksRow(
                                    number: "3",
                                    text: "Tap the link to sign in instantly"
                                )
                            }
                        }
                        .padding(.horizontal, 32)
                        
                        // Error Message
                        if let error = authViewModel.errorMessage {
                            Text(error)
                                .font(.caption)
                                .foregroundStyle(.red)
                                .padding(.horizontal, 32)
                                .multilineTextAlignment(.center)
                        }
                        
                        // Send Link Button
                        Button {
                            sendLink()
                        } label: {
                            HStack {
                                if authViewModel.isLoading {
                                    ProgressView()
                                        .tint(.white)
                                } else {
                                    Image(systemName: "paperplane.fill")
                                    Text("Send Sign-In Link")
                                        .fontWeight(.semibold)
                                }
                            }
                            .frame(maxWidth: .infinity)
                            .padding()
                            .background(email.isEmpty ? Color.gray : Color.racingOrange)
                            .foregroundStyle(.white)
                            .cornerRadius(12)
                            .shadow(radius: 5)
                        }
                        .disabled(authViewModel.isLoading || email.isEmpty)
                        .padding(.horizontal, 32)
                        
                        Spacer(minLength: 40)
                    }
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        dismiss()
                    }
                    .foregroundStyle(.white)
                }
            }
        }
    }
    
    private func sendLink() {
        isEmailFocused = false
        
        Task {
            await authViewModel.sendSignInLink(to: email)
            
            if authViewModel.errorMessage == nil {
                linkSent = true
                dismiss()
            }
        }
    }
}

// MARK: - How It Works Row Component
struct HowItWorksRow: View {
    let number: String
    let text: String
    
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            ZStack {
                Circle()
                    .fill(Color.white.opacity(0.2))
                    .frame(width: 32, height: 32)
                
                Text(number)
                    .font(.headline)
                    .foregroundStyle(.white)
            }
            
            Text(text)
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.9))
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

#Preview {
    EmailLinkSignInView(linkSent: .constant(false))
        .environmentObject(AuthViewModel())
}
