// AuthView.swift
// LapCoachAI - SwiftUI view for login/register with email/password and guest login

import SwiftUI

struct AuthView: View {
    @EnvironmentObject private var authViewModel: AuthViewModel

    @State private var mode: Mode = .login

    enum Mode {
        case login
        case signup
    }

    var body: some View {
        NavigationStack {
            Group {
                switch mode {
                case .login:
                    DriverLoginView(onCreateAccount: { mode = .signup })
                case .signup:
                    JoinGridSignUpView(onLogin: { mode = .login })
                }
            }
            .animation(.easeInOut(duration: 0.25), value: mode)
        }
    }
}

// MARK: - Papaya radial glow over the ink ground (shared auth backdrop)
private struct AuthBackdrop: View {
    var body: some View {
        ZStack {
            Theme.Palette.ink.ignoresSafeArea()
            RadialGradient(
                colors: [Theme.Palette.accent.opacity(0.14), .clear],
                center: UnitPoint(x: 0.72, y: 0.0),
                startRadius: 0,
                endRadius: 360
            )
            .ignoresSafeArea()
            .allowsHitTesting(false)
        }
    }
}

// MARK: - Login Screen — "Welcome back"
private struct DriverLoginView: View {
    @EnvironmentObject private var authViewModel: AuthViewModel

    @State private var email = ""
    @State private var password = ""
    @State private var isPasswordVisible = false

    @FocusState private var focusedField: Field?
    enum Field { case email, password }

    let onCreateAccount: () -> Void

    var body: some View {
        ZStack {
            AuthBackdrop()

            VStack(spacing: Theme.Space.lg) {
                Spacer(minLength: 12)

                // Brand + heading
                VStack(spacing: Theme.Space.md) {
                    BrandMark(size: 56)

                    Text("Welcome back")
                        .font(Theme.Typo.display(28, .black))
                        .foregroundStyle(Theme.Palette.text)

                    Text("Your laps are waiting.")
                        .font(Theme.Typo.body(13))
                        .foregroundStyle(Theme.Palette.muted)
                }

                VStack(spacing: Theme.Space.md) {
                    loginField(
                        icon: "envelope",
                        placeholder: "Driver Email",
                        text: $email,
                        keyboard: .emailAddress,
                        isSecure: false,
                        showToggle: false
                    )
                    .focused($focusedField, equals: .email)
                    .submitLabel(.next)
                    .onSubmit { focusedField = .password }

                    loginField(
                        icon: "lock",
                        placeholder: "Password",
                        text: $password,
                        keyboard: .default,
                        isSecure: !isPasswordVisible,
                        showToggle: true,
                        isPasswordVisible: $isPasswordVisible
                    )
                    .focused($focusedField, equals: .password)
                    .submitLabel(.go)
                    .onSubmit { signIn() }
                }
                .padding(.top, 6)
                .padding(.horizontal, Theme.Space.lg)

                HStack {
                    Spacer()
                    Button("Forgot password?") {
                        Task { await authViewModel.sendPasswordResetEmail(email: email.trimmed) }
                    }
                    .font(Theme.Typo.body(13, .semibold))
                    .foregroundStyle(email.trimmed.isEmpty ? Theme.Palette.faint : Theme.Palette.accent)
                    .disabled(email.trimmed.isEmpty)
                }
                .padding(.horizontal, Theme.Space.lg)

                Button {
                    signIn()
                } label: {
                    HStack(spacing: 10) {
                        if authViewModel.isLoading {
                            ProgressView().tint(Theme.Palette.accentInk)
                        }
                        Text("Sign in")
                        Image(systemName: "arrow.right")
                    }
                }
                .buttonStyle(PrimaryButtonStyle())
                .padding(.horizontal, Theme.Space.lg)
                .disabled(authViewModel.isLoading)

                dividerLabel("OR CONTINUE WITH")
                    .padding(.horizontal, Theme.Space.lg)

                HStack(spacing: Theme.Space.md) {
                    socialButton(icon: "apple.logo", title: "Apple")
                    socialButton(icon: "g.circle", title: "Google")
                }
                .padding(.horizontal, Theme.Space.lg)

                Spacer()

                HStack(spacing: 6) {
                    Text("New here?")
                        .foregroundStyle(Theme.Palette.muted)
                    Button("Join the grid") {
                        onCreateAccount()
                    }
                    .foregroundStyle(Theme.Palette.accent)
                    .fontWeight(.bold)
                }
                .font(Theme.Typo.body(13))
                .padding(.bottom, Theme.Space.xl)

                if let error = authViewModel.errorMessage {
                    Text(error)
                        .font(Theme.Typo.body(12))
                        .foregroundStyle(Theme.Palette.loss)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, Theme.Space.lg)
                        .padding(.bottom, 8)
                }
            }
        }
        .navigationBarHidden(true)
    }

    @ViewBuilder
    private func loginField(
        icon: String,
        placeholder: String,
        text: Binding<String>,
        keyboard: UIKeyboardType,
        isSecure: Bool,
        showToggle: Bool,
        isPasswordVisible: Binding<Bool> = .constant(false)
    ) -> some View {
        ZStack(alignment: .trailing) {
            Group {
                if isSecure {
                    SecureField(placeholder, text: text)
                        .textContentType(.password)
                } else {
                    TextField(placeholder, text: text)
                        .textContentType(icon == "envelope" ? .emailAddress : .username)
                        .keyboardType(keyboard)
                        .autocapitalization(.none)
                }
            }
            .textFieldStyle(RacingTextFieldStyle())

            if showToggle {
                Button {
                    isPasswordVisible.wrappedValue.toggle()
                } label: {
                    Image(systemName: isPasswordVisible.wrappedValue ? "eye" : "eye.slash")
                        .foregroundStyle(Theme.Palette.muted)
                }
                .padding(.trailing, 14)
            }
        }
    }

    private func dividerLabel(_ text: String) -> some View {
        HStack(spacing: Theme.Space.md) {
            Rectangle().fill(Theme.Palette.hairline).frame(height: 1)
            Text(text).microlabel()
            Rectangle().fill(Theme.Palette.hairline).frame(height: 1)
        }
    }

    private func socialButton(icon: String, title: String) -> some View {
        Button { }
        label: {
            HStack(spacing: 8) {
                Image(systemName: icon)
                Text(title)
            }
        }
        .buttonStyle(SecondaryButtonStyle())
    }

    private func signIn() {
        focusedField = nil
        Task {
            await authViewModel.signIn(email: email.trimmed, password: password)
        }
    }
}

// MARK: - Sign Up — "Join the grid"
private struct JoinGridSignUpView: View {
    @EnvironmentObject private var authViewModel: AuthViewModel

    @State private var email = ""
    @State private var password = ""
    @State private var confirmPassword = ""
    @State private var agreeTerms = false
    @State private var isPasswordVisible = false
    @State private var isConfirmVisible = false

    let onLogin: () -> Void

    var body: some View {
        ZStack {
            AuthBackdrop()

            VStack(spacing: Theme.Space.md) {
                HStack {
                    Button { onLogin() } label: {
                        Image(systemName: "chevron.left")
                            .font(Theme.Typo.display(18, .semibold))
                            .foregroundStyle(Theme.Palette.text)
                    }
                    Spacer()
                }
                .padding(.horizontal, Theme.Space.lg)
                .padding(.top, Theme.Space.md)

                // Brand + heading
                VStack(spacing: Theme.Space.md) {
                    BrandMark(size: 56)

                    Text("Join the grid")
                        .font(Theme.Typo.display(28, .black))
                        .foregroundStyle(Theme.Palette.text)

                    Text("Track every turn with AI-powered precision.")
                        .font(Theme.Typo.body(13))
                        .foregroundStyle(Theme.Palette.muted)
                        .multilineTextAlignment(.center)
                }

                VStack(alignment: .leading, spacing: Theme.Space.sm) {
                    label("EMAIL ADDRESS")
                    darkField(icon: "envelope", placeholder: "racer@example.com", text: $email, isSecure: false, showToggle: false)

                    label("PASSWORD")
                    darkField(icon: "lock", placeholder: "Password", text: $password, isSecure: !isPasswordVisible, showToggle: true, toggle: $isPasswordVisible)

                    label("CONFIRM PASSWORD")
                    darkField(icon: "lock", placeholder: "Confirm password", text: $confirmPassword, isSecure: !isConfirmVisible, showToggle: true, toggle: $isConfirmVisible)
                }
                .padding(.horizontal, Theme.Space.lg)

                HStack(alignment: .top, spacing: Theme.Space.md) {
                    Button {
                        agreeTerms.toggle()
                    } label: {
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(agreeTerms ? Theme.Palette.accent : Color.clear)
                            .frame(width: 22, height: 22)
                            .overlay(
                                RoundedRectangle(cornerRadius: 5, style: .continuous)
                                    .strokeBorder(agreeTerms ? Theme.Palette.accent : Theme.Palette.hairline, lineWidth: 1.5)
                            )
                            .overlay(
                                Image(systemName: "checkmark")
                                    .font(Theme.Typo.body(11, .bold))
                                    .foregroundStyle(Theme.Palette.accentInk)
                                    .opacity(agreeTerms ? 1 : 0)
                            )
                    }

                    Group {
                        Text("I agree to the ")
                            .foregroundStyle(Theme.Palette.muted)
                        + Text("Terms of Service")
                            .foregroundStyle(Theme.Palette.accent)
                            .fontWeight(.bold)
                        + Text(" and ")
                            .foregroundStyle(Theme.Palette.muted)
                        + Text("Privacy Policy")
                            .foregroundStyle(Theme.Palette.accent)
                            .fontWeight(.bold)
                        + Text(".")
                            .foregroundStyle(Theme.Palette.muted)
                    }
                    .font(Theme.Typo.body(13))

                    Spacer()
                }
                .padding(.horizontal, Theme.Space.lg)
                .padding(.top, 4)

                Button {
                    signUp()
                } label: {
                    HStack(spacing: 10) {
                        if authViewModel.isLoading {
                            ProgressView().tint(Theme.Palette.accentInk)
                        }
                        Text("Join the grid")
                        Image(systemName: "arrow.right")
                    }
                }
                .buttonStyle(PrimaryButtonStyle())
                .padding(.horizontal, Theme.Space.lg)
                .disabled(!canSubmit)
                .opacity(canSubmit ? 1 : 0.5)

                dividerLabel("OR CONTINUE WITH")
                    .padding(.horizontal, Theme.Space.lg)

                HStack(spacing: Theme.Space.md) {
                    socialButton(icon: "g.circle", title: "Google")
                    socialButton(icon: "apple.logo", title: "Apple")
                }
                .padding(.horizontal, Theme.Space.lg)

                Spacer()

                HStack(spacing: 6) {
                    Text("Already have an account?")
                        .foregroundStyle(Theme.Palette.muted)
                    Button("Log In") { onLogin() }
                        .foregroundStyle(Theme.Palette.accent)
                        .fontWeight(.bold)
                }
                .font(Theme.Typo.body(13))
                .padding(.bottom, Theme.Space.lg)

                if let error = authViewModel.errorMessage {
                    Text(error)
                        .font(Theme.Typo.body(12))
                        .foregroundStyle(Theme.Palette.loss)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, Theme.Space.lg)
                        .padding(.bottom, 10)
                }
            }
        }
        .navigationBarHidden(true)
    }

    private var canSubmit: Bool {
        !authViewModel.isLoading &&
        agreeTerms &&
        email.trimmed.isValidEmail &&
        password.count >= 6 &&
        password == confirmPassword
    }

    private func label(_ text: String) -> some View {
        Text(text).microlabel()
    }

    @ViewBuilder
    private func darkField(
        icon: String,
        placeholder: String,
        text: Binding<String>,
        isSecure: Bool,
        showToggle: Bool,
        toggle: Binding<Bool> = .constant(false)
    ) -> some View {
        ZStack(alignment: .trailing) {
            Group {
                if isSecure {
                    SecureField(placeholder, text: text)
                        .textContentType(.password)
                } else {
                    TextField(placeholder, text: text)
                        .textContentType(icon == "envelope" ? .emailAddress : .username)
                        .keyboardType(icon == "envelope" ? .emailAddress : .default)
                        .autocapitalization(.none)
                }
            }
            .textFieldStyle(RacingTextFieldStyle())

            if showToggle {
                Button {
                    toggle.wrappedValue.toggle()
                } label: {
                    Image(systemName: toggle.wrappedValue ? "eye" : "eye.slash")
                        .foregroundStyle(Theme.Palette.muted)
                }
                .padding(.trailing, 14)
            }
        }
    }

    private func dividerLabel(_ text: String) -> some View {
        HStack(spacing: Theme.Space.md) {
            Rectangle().fill(Theme.Palette.hairline).frame(height: 1)
            Text(text).microlabel()
            Rectangle().fill(Theme.Palette.hairline).frame(height: 1)
        }
    }

    private func socialButton(icon: String, title: String) -> some View {
        Button { }
        label: {
            HStack(spacing: 8) {
                Image(systemName: icon)
                Text(title)
            }
        }
        .buttonStyle(SecondaryButtonStyle())
    }

    private func signUp() {
        Task {
            authViewModel.errorMessage = nil

            guard password == confirmPassword else {
                authViewModel.errorMessage = "Passwords do not match"
                return
            }

            guard agreeTerms else {
                authViewModel.errorMessage = "Please accept Terms & Privacy Policy"
                return
            }

            await authViewModel.signUp(email: email.trimmed, password: password)
        }
    }
}

#Preview {
    AuthView()
        .environmentObject(AuthViewModel())
}
