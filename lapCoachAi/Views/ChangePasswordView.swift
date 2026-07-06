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
            case .weak: return Theme.Palette.loss
            case .medium: return Theme.Palette.warn
            case .strong: return Theme.Palette.gain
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
                // Screen ground: ink with a soft papaya glow (matches the auth mockup).
                Theme.Palette.ink
                    .ignoresSafeArea()
                RadialGradient(
                    colors: [Theme.Palette.accent.opacity(0.14), .clear],
                    center: UnitPoint(x: 0.72, y: 0.0),
                    startRadius: 0,
                    endRadius: 420
                )
                .ignoresSafeArea()
                .allowsHitTesting(false)

                ScrollView {
                    VStack(spacing: 24) {
                        // Header
                        VStack(spacing: 10) {
                            Image(systemName: "lock.rotation")
                                .font(Theme.Typo.display(30, .semibold))
                                .foregroundStyle(Theme.Palette.accent)
                                .frame(width: 64, height: 64)
                                .background(
                                    RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                                        .fill(Theme.Palette.elevated)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                                        .strokeBorder(Theme.Palette.hairline, lineWidth: 1)
                                )

                            Text("Change Password")
                                .font(Theme.Typo.display(24, .bold))
                                .foregroundStyle(Theme.Palette.text)

                            Text("Keep your account secure")
                                .font(Theme.Typo.body(14))
                                .foregroundStyle(Theme.Palette.muted)
                        }
                        .padding(.top, 40)

                        // Password Fields
                        VStack(spacing: 20) {
                            // Current Password
                            VStack(alignment: .leading, spacing: 8) {
                                Text("Current Password")
                                    .microlabel()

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
                                    .microlabel()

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
                                                .fill(index < passwordStrength.rawValue ? passwordStrength.color : Theme.Palette.hairline)
                                                .frame(height: 4)
                                                .cornerRadius(2)
                                        }
                                    }

                                    Text(passwordStrength.text)
                                        .font(Theme.Typo.mono(11, .semibold))
                                        .foregroundStyle(passwordStrength.color)
                                }
                            }
                            
                            // Confirm New Password
                            VStack(alignment: .leading, spacing: 8) {
                                Text("Confirm New Password")
                                    .microlabel()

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
                                    .font(Theme.Typo.body(12, .medium))
                                    .foregroundStyle(newPassword == confirmPassword ? Theme.Palette.gain : Theme.Palette.loss)
                                }
                            }

                            // Password Requirements
                            VStack(alignment: .leading, spacing: 8) {
                                Text("Password Requirements")
                                    .microlabel()

                                PasswordRequirementRow(text: "At least 6 characters", met: newPassword.count >= 6)
                                PasswordRequirementRow(text: "Contains uppercase letter", met: newPassword.range(of: "[A-Z]", options: .regularExpression) != nil)
                                PasswordRequirementRow(text: "Contains number", met: newPassword.range(of: "[0-9]", options: .regularExpression) != nil)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .lcCard(padding: 14)

                            // Error Message
                            if let error = authViewModel.errorMessage {
                                Text(error)
                                    .font(Theme.Typo.body(12, .medium))
                                    .foregroundStyle(Theme.Palette.loss)
                                    .padding(.horizontal)
                                    .multilineTextAlignment(.center)
                            }

                            // Change Password Button
                            Button {
                                handleChangePassword()
                            } label: {
                                if authViewModel.isLoading {
                                    ProgressView()
                                        .tint(Theme.Palette.accentInk)
                                } else {
                                    Text("Change Password")
                                }
                            }
                            .buttonStyle(PrimaryButtonStyle())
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
                    .foregroundStyle(Theme.Palette.accent)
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
                .font(Theme.Typo.body(12))
                .foregroundStyle(met ? Theme.Palette.gain : Theme.Palette.muted)

            Text(text)
                .font(Theme.Typo.body(12))
                .foregroundStyle(met ? Theme.Palette.text : Theme.Palette.muted)
        }
    }
}

#Preview {
    ChangePasswordView()
        .environmentObject(AuthViewModel())
}
