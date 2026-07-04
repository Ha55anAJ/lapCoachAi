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

// MARK: - Login Screen (white)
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
            Color.white.ignoresSafeArea()

            VStack(spacing: 20) {
                HStack {
                    Image(systemName: "chevron.left")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(.black)
                    Spacer()
                    Text("DRIVER LOGIN")
                        .font(.headline.weight(.bold))
                        .foregroundStyle(.black)
                    Spacer()
                    Color.clear.frame(width: 24)
                }
                .padding(.horizontal, 20)
                .padding(.top, 14)

                Spacer(minLength: 10)

                // Center icon
                ZStack {
                    RoundedRectangle(cornerRadius: 18)
                        .fill(Color.white)
                        .frame(width: 92, height: 92)
                        .overlay(
                            RoundedRectangle(cornerRadius: 18)
                                .stroke(Color.black.opacity(0.12), lineWidth: 2)
                        )
                        .shadow(color: .black.opacity(0.06), radius: 20, y: 10)

                    Image(systemName: "gauge.with.needle")
                        .font(.system(size: 42, weight: .bold))
                        .foregroundStyle(Color.racingRed)
                }

                Text("ACCESS TELEMETRY")
                    .font(.system(size: 34, weight: .black))
                    .foregroundStyle(.black)

                HStack(spacing: 8) {
                    Image(systemName: "sparkles")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(Color.racingRed)
                    Text("POWERED BY GEMINI INSIGHTS")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.black.opacity(0.55))
                }

                VStack(spacing: 14) {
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
                .padding(.horizontal, 24)

                HStack {
                    Spacer()
                    Button("FORGOT PASSWORD?") {
                        Task { await authViewModel.sendPasswordResetEmail(email: email.trimmed) }
                    }
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(.black)
                    .opacity(email.trimmed.isEmpty ? 0.35 : 1)
                    .disabled(email.trimmed.isEmpty)
                }
                .padding(.horizontal, 28)

                Button {
                    signIn()
                } label: {
                    HStack(spacing: 12) {
                        if authViewModel.isLoading {
                            ProgressView().tint(.white)
                        }
                        Text("START ENGINE")
                            .font(.headline.weight(.heavy))
                            .tracking(1)
                        Image(systemName: "arrow.right")
                            .font(.headline.weight(.heavy))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 18)
                    .background(Color.racingRed)
                    .foregroundStyle(.white)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .shadow(color: .black.opacity(0.15), radius: 18, y: 10)
                }
                .padding(.horizontal, 24)
                .disabled(authViewModel.isLoading)

                // Divider
                HStack(spacing: 12) {
                    Rectangle().fill(Color.black.opacity(0.12)).frame(height: 1)
                    Text("OR CONTINUE WITH")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.black.opacity(0.45))
                    Rectangle().fill(Color.black.opacity(0.12)).frame(height: 1)
                }
                .padding(.horizontal, 24)
                .padding(.top, 6)

                HStack(spacing: 12) {
                    socialButton(title: "", icon: "apple.logo")
                    socialButtonGoogle()
                }
                .padding(.horizontal, 24)

                Spacer()

                HStack(spacing: 6) {
                    Text("New Driver?")
                        .foregroundStyle(.black.opacity(0.6))
                    Button("Create Account") {
                        onCreateAccount()
                    }
                    .foregroundStyle(Color.racingRed)
                    .fontWeight(.bold)
                }
                .padding(.bottom, 28)

                if let error = authViewModel.errorMessage {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(Color.racingRed)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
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
        HStack(spacing: 12) {
            Image(systemName: icon)
                .foregroundStyle(.black.opacity(0.7))
                .frame(width: 20)

            if isSecure {
                SecureField(placeholder, text: text)
                    .textContentType(.password)
            } else {
                TextField(placeholder, text: text)
                    .textContentType(icon == "envelope" ? .emailAddress : .username)
                    .keyboardType(keyboard)
                    .autocapitalization(.none)
            }

            if showToggle {
                Button {
                    isPasswordVisible.wrappedValue.toggle()
                } label: {
                    Image(systemName: isPasswordVisible.wrappedValue ? "eye" : "eye.slash")
                        .foregroundStyle(.black.opacity(0.55))
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 18)
        .background(Color.white)
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(Color.black.opacity(0.18), lineWidth: 2)
        )
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func socialButton(title: String, icon: String) -> some View {
        Button { }
        label: {
            HStack {
                Image(systemName: icon)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.black)
                if !title.isEmpty {
                    Text(title)
                        .foregroundStyle(.black)
                        .fontWeight(.semibold)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
            .background(Color.white)
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(Color.black.opacity(0.16), lineWidth: 2)
            )
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }

    private func socialButtonGoogle() -> some View {
        Button { }
        label: {
            HStack {
                Image(systemName: "g.circle")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.black)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
            .background(Color.white)
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(Color.black.opacity(0.16), lineWidth: 2)
            )
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }

    private func signIn() {
        focusedField = nil
        Task {
            await authViewModel.signIn(email: email.trimmed, password: password)
        }
    }
}

// MARK: - Sign Up (dark grid)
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
            Color.black.ignoresSafeArea()

            // subtle grid
            gridBackground

            VStack(spacing: 16) {
                HStack {
                    Button { onLogin() } label: {
                        Image(systemName: "chevron.left")
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(.white)
                    }
                    Spacer()
                }
                .padding(.horizontal, 20)
                .padding(.top, 14)

                // logo
                VStack(spacing: 14) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 18)
                            .stroke(Color.racingRed, lineWidth: 3)
                            .frame(width: 84, height: 84)
                            .rotationEffect(.degrees(8))

                        Image(systemName: "gauge.with.needle")
                            .font(.system(size: 34, weight: .bold))
                            .foregroundStyle(Color.racingRed)
                    }

                    Text("JOIN THE GRID")
                        .font(.system(size: 36, weight: .black))
                        .foregroundStyle(.white)
                        .italic()

                    Text("Track every turn with AI-powered\nprecision.\nStart your engine.")
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.55))
                        .multilineTextAlignment(.center)
                }
                .padding(.top, 6)

                VStack(alignment: .leading, spacing: 12) {
                    label("EMAIL ADDRESS")
                    darkField(icon: "envelope", placeholder: "racer@example.com", text: $email, isSecure: false, showToggle: false)

                    label("PASSWORD")
                    darkField(icon: "lock", placeholder: "••••••••", text: $password, isSecure: !isPasswordVisible, showToggle: true, toggle: $isPasswordVisible)

                    label("CONFIRM PASSWORD")
                    darkField(icon: "lock", placeholder: "••••••••", text: $confirmPassword, isSecure: !isConfirmVisible, showToggle: true, toggle: $isConfirmVisible)
                }
                .padding(.horizontal, 20)

                HStack(alignment: .top, spacing: 12) {
                    Button {
                        agreeTerms.toggle()
                    } label: {
                        RoundedRectangle(cornerRadius: 4)
                            .stroke(Color.white.opacity(0.55), lineWidth: 2)
                            .background(agreeTerms ? Color.racingRed : Color.clear)
                            .frame(width: 22, height: 22)
                            .overlay(
                                Image(systemName: "checkmark")
                                    .font(.caption.bold())
                                    .foregroundStyle(.white)
                                    .opacity(agreeTerms ? 1 : 0)
                            )
                    }

                    Group {
                        Text("I agree to the ")
                            .foregroundStyle(.white.opacity(0.65))
                        + Text("Terms of Service")
                            .foregroundStyle(Color.racingRed)
                            .fontWeight(.bold)
                        + Text(" and ")
                            .foregroundStyle(.white.opacity(0.65))
                        + Text("Privacy\nPolicy")
                            .foregroundStyle(Color.racingRed)
                            .fontWeight(.bold)
                        + Text(".")
                            .foregroundStyle(.white.opacity(0.65))
                    }
                    .font(.subheadline)

                    Spacer()
                }
                .padding(.horizontal, 20)
                .padding(.top, 4)

                Button {
                    signUp()
                } label: {
                    HStack(spacing: 12) {
                        if authViewModel.isLoading {
                            ProgressView().tint(.white)
                        }
                        Text("START ENGINE")
                            .font(.headline.weight(.heavy))
                            .tracking(1)
                        Image(systemName: "arrow.right")
                            .font(.headline.weight(.heavy))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 18)
                    .background(Color.racingRed)
                    .foregroundStyle(.white)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .shadow(color: Color.racingRed.opacity(0.35), radius: 22, y: 10)
                }
                .padding(.horizontal, 20)
                .disabled(!canSubmit)
                .opacity(canSubmit ? 1 : 0.5)

                // Divider + social
                HStack(spacing: 12) {
                    Rectangle().fill(Color.white.opacity(0.18)).frame(height: 1)
                    Text("Or continue with")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.45))
                    Rectangle().fill(Color.white.opacity(0.18)).frame(height: 1)
                }
                .padding(.horizontal, 20)

                HStack(spacing: 12) {
                    darkSocialButton(icon: "g.circle", title: "Google")
                    darkSocialButton(icon: "apple.logo", title: "Apple")
                }
                .padding(.horizontal, 20)

                Spacer()

                HStack(spacing: 6) {
                    Text("Already have an account?")
                        .foregroundStyle(.white.opacity(0.5))
                    Button("Log In") { onLogin() }
                        .foregroundStyle(Color.racingRed)
                        .fontWeight(.bold)
                }
                .padding(.bottom, 22)

                if let error = authViewModel.errorMessage {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(Color.racingRed)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 20)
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
        Text(text)
            .font(.caption.weight(.bold))
            .foregroundStyle(.white.opacity(0.7))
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
        HStack(spacing: 12) {
            Spacer(minLength: 0)

            if isSecure {
                SecureField(placeholder, text: text)
                    .textContentType(.password)
                    .foregroundStyle(.white)
            } else {
                TextField(placeholder, text: text)
                    .textContentType(icon == "envelope" ? .emailAddress : .username)
                    .keyboardType(icon == "envelope" ? .emailAddress : .default)
                    .autocapitalization(.none)
                    .foregroundStyle(.white)
            }

            if showToggle {
                Button {
                    toggle.wrappedValue.toggle()
                } label: {
                    Image(systemName: toggle.wrappedValue ? "eye" : "eye.slash")
                        .foregroundStyle(.white.opacity(0.55))
                }
            } else {
                Image(systemName: icon)
                    .foregroundStyle(.white.opacity(0.5))
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 18)
        .background(Color.white.opacity(0.10))
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(Color.white.opacity(0.15), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func darkSocialButton(icon: String, title: String) -> some View {
        Button { }
        label: {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .foregroundStyle(.white.opacity(0.85))
                Text(title)
                    .foregroundStyle(.white.opacity(0.85))
                    .font(.subheadline.weight(.semibold))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
            .background(Color.white.opacity(0.10))
            .overlay(
                RoundedRectangle(cornerRadius: 14)
                    .stroke(Color.white.opacity(0.14), lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }

    private var gridBackground: some View {
        GeometryReader { proxy in
            let size = proxy.size
            Path { path in
                let spacing: CGFloat = 44
                var y: CGFloat = 0
                while y < size.height {
                    path.move(to: CGPoint(x: 0, y: y))
                    path.addLine(to: CGPoint(x: size.width, y: y))
                    y += spacing
                }

                var x: CGFloat = 0
                while x < size.width {
                    path.move(to: CGPoint(x: x, y: 0))
                    path.addLine(to: CGPoint(x: x, y: size.height))
                    x += spacing
                }
            }
            .stroke(Color.racingRed.opacity(0.18), lineWidth: 1)
            .overlay(
                LinearGradient(colors: [Color.black.opacity(0.2), Color.black.opacity(0.92)], startPoint: .top, endPoint: .bottom)
            )
        }
        .ignoresSafeArea()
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
