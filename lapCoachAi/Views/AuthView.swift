// AuthView.swift
// LapCoachAI - SwiftUI view for login/register with email/password and guest login

import SwiftUI

struct AuthView: View {
    @EnvironmentObject private var authViewModel: AuthViewModel
    
    @State private var email = ""
    @State private var password = ""
    @State private var isLoginMode = true
    @FocusState private var focusedField: Field?
    
    enum Field {
        case email, password
    }
    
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
                        
                        // App Branding
                        VStack(spacing: 12) {
                            Image(systemName: "flag.checkered.circle.fill")
                                .font(.system(size: 80))
                                .foregroundStyle(.white)
                                .shadow(radius: 10)
                            
                            Text("LapCoachAI")
                                .font(.largeTitle)
                                .fontWeight(.bold)
                                .foregroundStyle(.white)
                            
                            Text("Track your karting performance")
                                .font(.subheadline)
                                .foregroundStyle(.white.opacity(0.9))
                        }
                        .padding(.top, 20)
                        
                        // Auth Form
                        VStack(spacing: 20) {
                            // Email Field
                            VStack(alignment: .leading, spacing: 8) {
                                Text("Email")
                                    .font(.subheadline)
                                    .foregroundStyle(.white.opacity(0.9))
                                
                                TextField("email@example.com", text: $email)
                                    .textFieldStyle(RacingTextFieldStyle())
                                    .textContentType(.emailAddress)
                                    .autocapitalization(.none)
                                    .keyboardType(.emailAddress)
                                    .focused($focusedField, equals: .email)
                                    .submitLabel(.next)
                                    .onSubmit { focusedField = .password }
                            }
                            
                            // Password Field
                            VStack(alignment: .leading, spacing: 8) {
                                Text("Password")
                                    .font(.subheadline)
                                    .foregroundStyle(.white.opacity(0.9))
                                
                                SecureField("Password", text: $password)
                                    .textFieldStyle(RacingTextFieldStyle())
                                    .textContentType(isLoginMode ? .password : .newPassword)
                                    .focused($focusedField, equals: .password)
                                    .submitLabel(.go)
                                    .onSubmit { handleSubmit() }
                            }
                            
                            // Error Message
                            if let error = authViewModel.errorMessage {
                                Text(error)
                                    .font(.caption)
//                                    .foregroundColor(.red)
                                    .padding(.horizontal)
                                    .multilineTextAlignment(.center)
                            }
                            
                            // Submit Button
                            Button {
                                handleSubmit()
                            } label: {
                                HStack {
                                    if authViewModel.isLoading {
                                        ProgressView()
                                            .tint(.white)
                                    } else {
                                        Text(isLoginMode ? "Sign In" : "Register")
                                            .fontWeight(.semibold)
                                    }
                                }
                                .frame(maxWidth: .infinity)
                                .padding()
                                .background(Color.racingBlue)
                                .foregroundStyle(.white)
                                .cornerRadius(12)
                                .shadow(radius: 5)
                            }
                            .disabled(authViewModel.isLoading || email.isEmpty || password.isEmpty)
                            
                            // Toggle Mode
                            Button {
                                isLoginMode.toggle()
                            } label: {
                                Text(isLoginMode ? "Don't have an account? Register" : "Already have an account? Sign In")
                                    .font(.subheadline)
                                    .foregroundStyle(.white)
                            }
                            
                            // Divider
                            HStack {
                                Rectangle()
                                    .fill(Color.white.opacity(0.3))
                                    .frame(height: 1)
                                Text("OR")
                                    .font(.caption)
                                    .foregroundStyle(.white.opacity(0.7))
                                Rectangle()
                                    .fill(Color.white.opacity(0.3))
                                    .frame(height: 1)
                            }
                            .padding(.vertical, 8)
                            
                            // Guest Login
                            Button {
                                Task {
                                    await authViewModel.signInAnonymously()
                                }
                            } label: {
                                HStack {
                                    Image(systemName: "person.fill")
                                    Text("Continue as Guest")
                                }
                                .frame(maxWidth: .infinity)
                                .padding()
                                .background(Color.white.opacity(0.2))
                                .foregroundStyle(.white)
                                .cornerRadius(12)
                            }
                            .disabled(authViewModel.isLoading)
                        }
                        .padding(.horizontal, 32)
                        
                        Spacer(minLength: 40)
                        
                        Text("By continuing, you agree to our Terms & Privacy Policy")
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.7))
                            .multilineTextAlignment(.center)
                            .padding(.bottom, 20)
                    }
                }
            }
            .navigationBarHidden(true)
        }
    }
    
    private func handleSubmit() {
        focusedField = nil
        Task {
            if isLoginMode {
                await authViewModel.signIn(email: email, password: password)
            } else {
                await authViewModel.signUp(email: email, password: password)
            }
        }
    }
}

// MARK: - Custom Text Field Style
struct RacingTextFieldStyle: TextFieldStyle {
    func _body(configuration: TextField<Self._Label>) -> some View {
        configuration
            .padding()
            .background(Color.white.opacity(0.9))
            .cornerRadius(10)
    }
}

#Preview {
    AuthView()
        .environmentObject(AuthViewModel())
}
