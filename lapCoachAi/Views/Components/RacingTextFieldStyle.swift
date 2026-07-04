// RacingTextFieldStyle.swift
// LapCoachAI - Dark, rounded text-field style for the racing-themed auth screens
// (used by ChangePasswordView). Translucent fill + hairline border on a dark surface.

import SwiftUI

struct RacingTextFieldStyle: TextFieldStyle {
    // The underscore-prefixed requirement is how SwiftUI expects a custom
    // TextFieldStyle to be implemented; it also styles SecureField.
    func _body(configuration: TextField<Self._Label>) -> some View {
        configuration
            .foregroundStyle(.white)
            .tint(Color.racingRed)
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .background(
                Color.white.opacity(0.08),
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Color.white.opacity(0.15), lineWidth: 1)
            )
    }
}
