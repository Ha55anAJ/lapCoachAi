// ChangePasswordView.swift
// LapCoachAI - Password change screen with current password verification

import SwiftUI

struct ChangePasswordView: View {
    @EnvironmentObject private var authViewModel: AuthViewModel
    @Environment(\.dismiss) private var dismiss
    
    @State private var currentPassword = ""
    @State private var newPassword = ""
    @State private var confirmPassword = ""
    @State private var showSuccessAlert = false
    @State private var passwordStrength: PasswordStrength = .weak
    
    @FocusState private var focusedField: Field?
    
    enum Field {
        case current, new, confirm
    }
    
    enum PasswordStrength: Int {
        case weak = 1, medium = 2, strong = 3
        
        var color: Color {
            switch self {
            case .weak: return .red
            case .medium: return .orange
            case .strong: return .green
            }
        }
        
        var text: String {
            switch self {
            case .weak: return "Weak"
            case .medium: return "Medium"
            case .strong: return "Strong"
            }
        }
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
                    VStack(spacing: 24) {
                        // Header
                        VStack(spacing: 8) {
                            Image(systemName: "lock.rotation")
                                .font(.system(size: 60))
                                .foregroundStyle(.white)
                            
                            Text("Change Password")
                                .font(.title2)
                                .fontWeight(.bold)
                                .foregroundStyle(.white)
                            
                            Text("Keep your account secure")
                                .font(.subheadline)
                                .foregroundStyle(.white.opacity(0.8))
                        }
                        .padding(.top, 40)
                        
                        // Password Fields
                        VStack(spacing: 20) {
                            // Current Password
                            VStack(alignment: .leading, spacing: 8) {
                                Text("Current Password")
                                    .font(.subheadline)
                                    .foregroundStyle(.white.opacity(0.9))
                                
                                SecureField("Enter current password", text: $currentPassword)
                                    .textFieldStyle(RacingTextFieldStyle())
                                    .textContentType(.password)
                                    .focused($focusedField, equals: .current)
                                    .submitLabel(.next)
                                    .onSubmit { focusedField = .new }
                            }
                            
                            // New Password
                            VStack(alignment: .leading, spacing: 8) {
                                Text("New Password")
                                    .font(.subheadline)
                                    .foregroundStyle(.white.opacity(0.9))
                                
                                SecureField("Enter new password", text: $newPassword)
                                    .textFieldStyle(RacingTextFieldStyle())
                                    .textContentType(.newPassword)
                                    .focused($focusedField, equals: .new)
                                    .submitLabel(.next)
                                    .onSubmit { focusedField = .confirm }
                                    .onChange(of: newPassword) { _, newValue in
                                        passwordStrength = calculatePasswordStrength(newValue)
                                    }
                                
                                // Password Strength Indicator
                                if !newPassword.isEmpty {
                                    HStack(spacing: 4) {
                                        ForEach(0..<3, id: \.self) { index in
                                            Rectangle()
                                                .fill(index < passwordStrength.rawValue ? passwordStrength.color : Color.white.opacity(0.3))
                                                .frame(height: 4)
                                                .cornerRadius(2)
                                        }
                                    }
                                    
                                    Text(passwordStrength.text)
                                        .font(.caption)
                                        .foregroundStyle(passwordStrength.color)
                                }
                            }
                            
                            // Confirm New Password
                            VStack(alignment: .leading, spacing: 8) {
                                Text("Confirm New Password")
                                    .font(.subheadline)
                                    .foregroundStyle(.white.opacity(0.9))
                                
                                SecureField("Confirm new password", text: $confirmPassword)
                                    .textFieldStyle(RacingTextFieldStyle())
                                    .textContentType(.newPassword)
                                    .focused($focusedField, equals: .confirm)
                                    .submitLabel(.done)
                                    .onSubmit { handleChangePassword() }
                                
                                // Password Match Indicator
                                if !confirmPassword.isEmpty {
                                    HStack(spacing: 4) {
                                        Image(systemName: newPassword == confirmPassword ? "checkmark.circle.fill" : "xmark.circle.fill")
                                        Text(newPassword == confirmPassword ? "Passwords match" : "Passwords don't match")
                                    }
                                    .font(.caption)
                                    .foregroundStyle(newPassword == confirmPassword ? .green : .red)
                                }
                            }
                            
                            // Password Requirements
                            VStack(alignment: .leading, spacing: 8) {
                                Text("Password Requirements:")
                                    .font(.caption)
                                    .foregroundStyle(.white.opacity(0.9))
                                
                                PasswordRequirementRow(text: "At least 6 characters", met: newPassword.count >= 6)
                                PasswordRequirementRow(text: "Contains uppercase letter", met: newPassword.range(of: "[A-Z]", options: .regularExpression) != nil)
                                PasswordRequirementRow(text: "Contains number", met: newPassword.range(of: "[0-9]", options: .regularExpression) != nil)
                            }
                            .padding()
                            .background(Color.white.opacity(0.1))
                            .cornerRadius(10)
                            
                            // Error Message
                            if let error = authViewModel.errorMessage {
                                Text(error)
                                    .font(.caption)
                                    .foregroundStyle(.red)
                                    .padding(.horizontal)
                                    .multilineTextAlignment(.center)
                            }
                            
                            // Change Password Button
                            Button {
                                handleChangePassword()
                            } label: {
                                HStack {
                                    if authViewModel.isLoading {
                                        ProgressView()
                                            .tint(.white)
                                    } else {
                                        Text("Change Password")
                                            .fontWeight(.semibold)
                                    }
                                }
                                .frame(maxWidth: .infinity)
                                .padding()
                                .background(isFormValid ? Color.racingBlue : Color.gray)
                                .foregroundStyle(.white)
                                .cornerRadius(12)
                                .shadow(radius: 5)
                            }
                            .disabled(!isFormValid || authViewModel.isLoading)
                        }
                        .padding(.horizontal, 32)
                    }
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") {
                        dismiss()
                    }
                    .foregroundStyle(.white)
                }
            }
            .alert("Password Changed", isPresented: $showSuccessAlert) {
                Button("OK") {
                    dismiss()
                }
            } message: {
                Text("Your password has been successfully updated.")
            }
        }
    }
    
    // MARK: - Validation
    
    private var isFormValid: Bool {
        !currentPassword.isEmpty &&
        !newPassword.isEmpty &&
        !confirmPassword.isEmpty &&
        newPassword == confirmPassword &&
        newPassword.count >= 6
    }
    
    private func calculatePasswordStrength(_ password: String) -> PasswordStrength {
        var strength = 0
        
        if password.count >= 8 { strength += 1 }
        if password.range(of: "[A-Z]", options: .regularExpression) != nil { strength += 1 }
        if password.range(of: "[0-9]", options: .regularExpression) != nil { strength += 1 }
        if password.range(of: "[!@#$%^&*(),.?\":{}|<>]", options: .regularExpression) != nil { strength += 1 }
        
        if strength <= 1 { return .weak }
        if strength <= 2 { return .medium }
        return .strong
    }
    
    private func handleChangePassword() {
        focusedField = nil
        
        guard newPassword == confirmPassword else {
            authViewModel.errorMessage = "Passwords don't match"
            return
        }
        
        guard newPassword.count >= 6 else {
            authViewModel.errorMessage = "Password must be at least 6 characters"
            return
        }
        
        Task {
            await authViewModel.changePassword(currentPassword: currentPassword, newPassword: newPassword)
            
            if authViewModel.errorMessage == nil {
                showSuccessAlert = true
            }
        }
    }
}

// MARK: - Password Requirement Row
struct PasswordRequirementRow: View {
    let text: String
    let met: Bool
    
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: met ? "checkmark.circle.fill" : "circle")
                .font(.caption)
                .foregroundStyle(met ? .green : .white.opacity(0.5))
            
            Text(text)
                .font(.caption)
                .foregroundStyle(.white.opacity(0.9))
        }
    }
}

#Preview {
    ChangePasswordView()
        .environmentObject(AuthViewModel())
}
