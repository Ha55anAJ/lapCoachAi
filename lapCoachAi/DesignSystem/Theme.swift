// Theme.swift
// LapCoachAI design system — the single source of truth for the UI revamp.
//
// Aesthetic: instrument-grade. Papaya (--accent) is reserved for actions and the
// racing line's "your line"; cyan (--live) is reserved for live instrument data;
// a ghost off-white (--ideal) draws the ideal line; gain/loss/warn are semantic only.
// Every token adapts to light & dark. Values are copied verbatim from the approved
// mockup (lapcoach-redesign.html).
//
// Migration note: the older `Color.racing*` / `Color.cardBackground` palette in
// Utilities/Extensions.swift is being retired as views move onto these tokens.

import SwiftUI
import UIKit

// MARK: - Hex construction

extension Color {
    /// sRGB color from a 0xRRGGBB hex literal.
    init(hex: UInt, opacity: Double = 1) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: opacity
        )
    }
}

extension UIColor {
    fileprivate convenience init(hex: UInt, alpha: CGFloat = 1) {
        self.init(
            red: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: alpha
        )
    }
}

/// A color that resolves differently in dark vs light. Captures only value types so it
/// is safe to evaluate as a static token regardless of actor isolation.
private func dyn(_ dark: UInt, _ light: UInt, darkA: CGFloat = 1, lightA: CGFloat = 1) -> Color {
    Color(uiColor: UIColor { trait in
        trait.userInterfaceStyle == .dark
            ? UIColor(hex: dark, alpha: darkA)
            : UIColor(hex: light, alpha: lightA)
    })
}

// MARK: - Theme namespace

enum Theme {

    // MARK: Palette
    enum Palette {
        // Grounds (dark → light)
        static let ink       = dyn(0x0A0D12, 0xEDF1F6)   // app background
        static let carbon    = dyn(0x131A23, 0xFFFFFF)   // cards / bars
        static let elevated  = dyn(0x1B2430, 0xF3F6FA)   // chips / inset fills
        static let hairline  = dyn(0x29333F, 0xDCE3EC)   // borders / dividers
        static let hairline2 = dyn(0x202934, 0xE7ECF3, darkA: 0.5) // faint table rules

        // Text
        static let text  = dyn(0xEDF2F8, 0x0D141C)
        static let muted = dyn(0x8A97A8, 0x586576)
        static let faint = dyn(0x5C6676, 0x93A0B2)

        // Brand & instrument
        static let accent    = dyn(0xFF5A1F, 0xEA4B14)   // papaya — actions & "your line"
        static let accentInk = dyn(0x0A0D12, 0xFFFFFF)   // text/glyphs on accent
        static let accentGlow = Color(hex: 0xFF8A3D)     // gradient companion for accent
        static let live      = dyn(0x22D3EE, 0x0C8FAC)   // cyan — live telemetry
        static let ideal     = dyn(0xEAF2FF, 0x1D2A3A)   // ghost ideal-line
        static let track     = dyn(0x232C38, 0xD6DEE8)   // track ribbon fill

        // Semantic (identical in both themes)
        static let gain = Color(hex: 0x22C55E)  // time gained / faster
        static let loss = Color(hex: 0xFB5B6B)  // time lost / slower / recording
        static let warn = Color(hex: 0xF5A524)  // caution / low confidence

        // Speed ramp stops (slow → fast)
        static let speedLo  = Color(hex: 0xFF3B30)
        static let speedMid = Color(hex: 0xFFB020)
        static let speedHi  = Color(hex: 0x2FD16B)
    }

    // MARK: Gradients
    enum Gradients {
        /// Papaya action gradient (buttons, logo mark, active tab).
        static let accent = LinearGradient(
            colors: [Palette.accent, Palette.accentGlow],
            startPoint: .topLeading, endPoint: .bottomTrailing)
        /// Slightly warmer variant used on primary buttons in the mockup.
        static let accentButton = LinearGradient(
            colors: [Palette.accent, Color(hex: 0xFF7A37)],
            startPoint: .topLeading, endPoint: .bottomTrailing)
        /// Horizontal speed ramp (red → amber → green), for line strokes / legends.
        static let speed = LinearGradient(
            colors: [Palette.speedLo, Palette.speedMid, Palette.speedHi],
            startPoint: .leading, endPoint: .trailing)
        /// Vertical speed ramp (bottom slow → top fast), for trace fills.
        static let speedVertical = LinearGradient(
            colors: [Palette.speedLo, Palette.speedMid, Palette.speedHi],
            startPoint: .bottom, endPoint: .top)
    }

    // MARK: Metrics
    enum Radius {
        static let card: CGFloat = 15
        static let button: CGFloat = 14
        static let pill: CGFloat = 6
        static let chip: CGFloat = 999
        static let screen: CGFloat = 30
        static let mark: CGFloat = 11
    }
    enum Space {
        static let xs: CGFloat = 6
        static let sm: CGFloat = 10
        static let md: CGFloat = 14
        static let lg: CGFloat = 20
        static let xl: CGFloat = 28
    }

    // MARK: Typography
    // SF Pro (default design) auto-selects Display/Text optical sizes; monospaced == SF Mono.
    enum Typo {
        static func display(_ size: CGFloat, _ weight: Font.Weight = .bold) -> Font {
            .system(size: size, weight: weight, design: .default)
        }
        static func body(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
            .system(size: size, weight: weight, design: .default)
        }
        /// Tabular monospaced — for all telemetry numbers.
        static func mono(_ size: CGFloat, _ weight: Font.Weight = .semibold) -> Font {
            .system(size: size, weight: weight, design: .monospaced)
        }

        /// The big cyan live-speed readout.
        static let bigSpeed = Font.system(size: 68, weight: .heavy, design: .monospaced)
    }
}

// MARK: - Reusable view styling

/// Standard card surface: carbon fill, hairline border, 15pt radius.
private struct LCCard: ViewModifier {
    var padding: CGFloat
    var radius: CGFloat
    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(Theme.Palette.carbon))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Theme.Palette.hairline, lineWidth: 1))
    }
}

/// Uppercase micro-label: 9.5pt bold, wide tracking, muted.
private struct MicrolabelStyle: ViewModifier {
    func body(content: Content) -> some View {
        content
            .font(Theme.Typo.body(9.5, .bold))
            .tracking(1.5)
            .textCase(.uppercase)
            .foregroundStyle(Theme.Palette.muted)
    }
}

/// Accent eyebrow: 12pt semibold, very wide tracking, uppercase, papaya.
private struct EyebrowStyle: ViewModifier {
    func body(content: Content) -> some View {
        content
            .font(Theme.Typo.body(12, .semibold))
            .tracking(2.4)
            .textCase(.uppercase)
            .foregroundStyle(Theme.Palette.accent)
    }
}

extension View {
    func lcCard(padding: CGFloat = 12, radius: CGFloat = Theme.Radius.card) -> some View {
        modifier(LCCard(padding: padding, radius: radius))
    }
    func microlabel() -> some View { modifier(MicrolabelStyle()) }
    func eyebrow() -> some View { modifier(EyebrowStyle()) }
}

// MARK: - Pill

/// Compact mono status tag. Kinds carry semantic tint + wash.
struct Pill: View {
    enum Kind { case neutral, live, gain, loss, warn }
    let text: String
    var kind: Kind = .neutral

    var body: some View {
        Text(text)
            .font(Theme.Typo.mono(9.5, .bold))
            .padding(.horizontal, 7)
            .padding(.vertical, 5)
            .foregroundStyle(foreground)
            .background(background)
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.pill, style: .continuous))
    }

    private var foreground: Color {
        switch kind {
        case .neutral: Theme.Palette.muted
        case .live:    Theme.Palette.live
        case .gain:    Theme.Palette.gain
        case .loss:    Theme.Palette.loss
        case .warn:    Theme.Palette.warn
        }
    }
    private var background: Color {
        switch kind {
        case .neutral: Theme.Palette.elevated
        case .live:    Theme.Palette.live.opacity(0.12)
        case .gain:    Theme.Palette.gain.opacity(0.13)
        case .loss:    Theme.Palette.loss.opacity(0.13)
        case .warn:    Theme.Palette.warn.opacity(0.14)
        }
    }
}

// MARK: - Button styles

/// Primary action: papaya gradient, heavy display text, soft glow.
struct PrimaryButtonStyle: ButtonStyle {
    var fill: Bool = true // fill available width
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.Typo.display(16, .heavy))
            .foregroundStyle(Theme.Palette.accentInk)
            .frame(maxWidth: fill ? .infinity : nil)
            .padding(.vertical, 13)
            .padding(.horizontal, fill ? 0 : 20)
            .background(Theme.Gradients.accentButton)
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous))
            .shadow(color: Theme.Palette.accent.opacity(0.45), radius: 12, y: 6)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// Secondary action: outlined carbon surface, text-colored label.
struct SecondaryButtonStyle: ButtonStyle {
    var fill: Bool = true
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.Typo.display(15, .semibold))
            .foregroundStyle(Theme.Palette.text)
            .frame(maxWidth: fill ? .infinity : nil)
            .padding(.vertical, 12)
            .padding(.horizontal, fill ? 0 : 18)
            .background(RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous).fill(Theme.Palette.carbon))
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous).strokeBorder(Theme.Palette.hairline, lineWidth: 1))
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

// MARK: - Logo mark

/// The rounded papaya "L" badge used in brand/auth chrome.
struct BrandMark: View {
    var size: CGFloat = 38
    var body: some View {
        Text("L")
            .font(Theme.Typo.display(size * 0.5, .black))
            .foregroundStyle(Theme.Palette.accentInk)
            .frame(width: size, height: size)
            .background(Theme.Gradients.accent)
            .clipShape(RoundedRectangle(cornerRadius: size * 0.29, style: .continuous))
            .shadow(color: Theme.Palette.accent.opacity(0.5), radius: 10, y: 6)
    }
}
