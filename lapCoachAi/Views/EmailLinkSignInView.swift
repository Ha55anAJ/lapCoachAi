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

                ScrollView {
                    VStack(spacing: Theme.Space.xl) {
                        Spacer(minLength: 32)

                        // Brand / email badge
                        VStack(spacing: Theme.Space.md) {
                            Image(systemName: "envelope.badge.fill")
                                .font(.system(size: 40, weight: .semibold))
                                .foregroundStyle(Theme.Palette.accentInk)
                                .frame(width: 84, height: 84)
                                .background(Theme.Gradients.accent)
                                .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                                .shadow(color: Theme.Palette.accent.opacity(0.5), radius: 16, y: 8)

                            Text("Sign In with Email Link")
                                .font(Theme.Typo.display(26, .black))
                                .tracking(-0.6)
                                .foregroundStyle(Theme.Palette.text)
                                .multilineTextAlignment(.center)

                            Text("We'll send you a magic link to sign in without a password")
                                .font(Theme.Typo.body(14))
                                .foregroundStyle(Theme.Palette.muted)
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 32)
                        }
                        .padding(.top, 12)

                        // Email Input
                        VStack(alignment: .leading, spacing: Theme.Space.sm) {
                            Text("Email Address")
                                .microlabel()

                            HStack(spacing: Theme.Space.sm) {
                                Image(systemName: "envelope.fill")
                                    .foregroundStyle(Theme.Palette.muted)

                                TextField("your.email@example.com", text: $email)
                                    .textContentType(.emailAddress)
                                    .keyboardType(.emailAddress)
                                    .autocapitalization(.none)
                                    .focused($isEmailFocused)
                                    .submitLabel(.send)
                                    .onSubmit { sendLink() }
                                    .foregroundStyle(Theme.Palette.text)
                                    .tint(Theme.Palette.accent)
                            }
                            .font(Theme.Typo.body(15))
                            .padding(Theme.Space.md)
                            .background(
                                RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous)
                                    .fill(Theme.Palette.elevated)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous)
                                    .strokeBorder(isEmailFocused ? Theme.Palette.accent : Theme.Palette.hairline, lineWidth: 1)
                            )
                            .shadow(color: isEmailFocused ? Theme.Palette.accent.opacity(0.22) : .clear, radius: 10)
                            .animation(.easeOut(duration: 0.15), value: isEmailFocused)
                        }
                        .padding(.horizontal, 32)

                        // How it Works — clean numbered steps
                        VStack(alignment: .leading, spacing: Theme.Space.md) {
                            Text("How it works")
                                .microlabel()

                            VStack(alignment: .leading, spacing: Theme.Space.md) {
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
                        .lcCard(padding: Theme.Space.md)
                        .padding(.horizontal, 32)

                        // Error Message
                        if let error = authViewModel.errorMessage {
                            Text(error)
                                .font(Theme.Typo.body(13))
                                .foregroundStyle(Theme.Palette.loss)
                                .multilineTextAlignment(.center)
                                .frame(maxWidth: .infinity)
                                .padding(Theme.Space.sm)
                                .background(
                                    RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous)
                                        .fill(Theme.Palette.loss.opacity(0.12))
                                )
                                .padding(.horizontal, 32)
                        }

                        // Send Link Button
                        Button {
                            sendLink()
                        } label: {
                            HStack(spacing: Theme.Space.sm) {
                                if authViewModel.isLoading {
                                    ProgressView()
                                        .tint(Theme.Palette.accentInk)
                                } else {
                                    Image(systemName: "paperplane.fill")
                                    Text("Send Sign-In Link")
                                }
                            }
                        }
                        .buttonStyle(PrimaryButtonStyle())
                        .opacity(email.isEmpty ? 0.55 : 1)
                        .disabled(authViewModel.isLoading || email.isEmpty)
                        .padding(.horizontal, 32)

                        Spacer(minLength: 32)
                    }
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        dismiss()
                    }
                    .foregroundStyle(Theme.Palette.muted)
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
        HStack(alignment: .top, spacing: Theme.Space.md) {
            Text(number)
                .font(Theme.Typo.mono(13, .bold))
                .foregroundStyle(Theme.Palette.accent)
                .frame(width: 30, height: 30)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(Theme.Palette.elevated)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(Theme.Palette.hairline, lineWidth: 1)
                )

            Text(text)
                .font(Theme.Typo.body(14))
                .foregroundStyle(Theme.Palette.muted)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

#Preview {
    EmailLinkSignInView(linkSent: .constant(false))
        .environmentObject(AuthViewModel())
}
