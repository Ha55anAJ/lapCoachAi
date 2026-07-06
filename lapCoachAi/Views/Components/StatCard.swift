// StatCard.swift
// LapCoachAI - Reusable stat tile.
// Moved out of LiveRecordingView.swift so HomeView keeps compiling after that
// orphaned view is deleted.

import SwiftUI

struct StatCard: View {
    let title: String
    let value: String
    let icon: String
    var color: Color = Theme.Palette.accent

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.sm) {
            // Tokened icon chip — elevated inset with hairline border.
            Image(systemName: icon)
                .font(Theme.Typo.body(12, .semibold))
                .foregroundStyle(color)
                .frame(width: 26, height: 26)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Theme.Palette.elevated)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Theme.Palette.hairline, lineWidth: 1)
                )

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .microlabel()

                Text(value)
                    .font(Theme.Typo.mono(21, .bold))
                    .tracking(-0.4)
                    .foregroundStyle(Theme.Palette.text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .lcCard()
    }
}
