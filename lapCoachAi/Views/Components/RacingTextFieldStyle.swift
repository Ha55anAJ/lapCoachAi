// RacingTextFieldStyle.swift
// LapCoachAI - Themed text-field style for the auth / account screens
// (used by AuthView, EmailLinkSignInView, ChangePasswordView).
// Elevated inset fill + hairline border on the app surface, papaya caret;
// the border lights papaya with a soft glow while the field is focused.

import SwiftUI

struct RacingTextFieldStyle: TextFieldStyle {
    // The underscore-prefixed requirement is how SwiftUI expects a custom
    // TextFieldStyle to be implemented; it also styles SecureField.
    func _body(configuration: TextField<Self._Label>) -> some View {
        configuration
            .font(Theme.Typo.body(16))
            .foregroundStyle(Theme.Palette.text)
            .tint(Theme.Palette.accent)
            .padding(.horizontal, Theme.Space.md)
            .padding(.vertical, Theme.Space.md)
            // The surface lives in the field's own background so it can read the
            // field's focus via `\.isFocused` — the supported way to react to
            // focus from inside a TextFieldStyle.
            .background { FieldSurface() }
    }

    /// Focus-aware inset surface: elevated fill + hairline border that turns
    /// papaya (with a faint accent glow) while the field is focused.
    private struct FieldSurface: View {
        @Environment(\.isFocused) private var isFocused

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous)
            shape
                .fill(Theme.Palette.elevated)
                .overlay {
                    shape.strokeBorder(
                        isFocused ? Theme.Palette.accent : Theme.Palette.hairline,
                        lineWidth: isFocused ? 1.5 : 1
                    )
                }
                .shadow(
                    color: Theme.Palette.accent.opacity(isFocused ? 0.22 : 0),
                    radius: isFocused ? 7 : 0,
                    y: 2
                )
                .animation(.easeOut(duration: 0.15), value: isFocused)
        }
    }
}
