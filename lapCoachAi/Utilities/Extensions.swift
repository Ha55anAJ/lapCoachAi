// Extensions.swift
// LapCoachAI - Helper extensions for formatting and styling

import Foundation
import SwiftUI
c
// MARK: - Date Extensions

extension Date {
    /// Format date as readable string (e.g., "Oct 24, 2025 at 3:45 PM")
    func formattedString() -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter.string(from: self)
    }
    
    /// Format date as short string (e.g., "Oct 24")
    func shortFormattedString() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "MMM d"
        return formatter.string(from: self)
    }
    
    /// Format as time only (e.g., "3:45 PM")
    func timeString() -> String {
        let formatter = DateFormatter()
        formatter.timeStyle = .short
        return formatter.string(from: self)
    }
}

// MARK: - Double Extensions

extension Double {
    /// Format time in seconds to mm:ss.SS format
    /// Example: 65.432 → "01:05.43"
    func formattedTime() -> String {
        let minutes = Int(self) / 60
        let seconds = Int(self) % 60
        let centiseconds = Int((self.truncatingRemainder(dividingBy: 1)) * 100)
        return String(format: "%02d:%02d.%02d", minutes, seconds, centiseconds)
    }
    
    /// Format speed in m/s to km/h with one decimal
    /// Example: 15.5 → "55.8 km/h"
    func formattedSpeedKmh() -> String {
        let kmh = self * 3.6
        return String(format: "%.1f km/h", kmh)
    }
    
    /// Format as decimal with specified places
    func formatted(decimalPlaces: Int) -> String {
        return String(format: "%.\(decimalPlaces)f", self)
    }
}

// MARK: - Color Extensions (Racing Theme)

extension Color {
    // Primary racing colors
    static let racingRed = Color(red: 0.9, green: 0.1, blue: 0.2)
    static let racingBlue = Color(red: 0.0, green: 0.4, blue: 0.8)
    static let racingGreen = Color(red: 0.0, green: 0.7, blue: 0.3)
    static let racingYellow = Color(red: 1.0, green: 0.8, blue: 0.0)
    static let racingOrange = Color(red: 1.0, green: 0.5, blue: 0.0)
    
    // Accent colors
    static let fastLap = Color(red: 0.0, green: 0.8, blue: 0.4) // Green for best times
    static let slowLap = Color(red: 0.9, green: 0.3, blue: 0.3) // Red for slow times
    static let mediumLap = Color(red: 1.0, green: 0.7, blue: 0.0) // Orange for medium
    
    // Track status colors
    static let recording = Color.red
    static let ready = Color.green
    static let paused = Color.orange
    
    // Background gradients
    static let primaryGradientStart = Color(red: 0.1, green: 0.2, blue: 0.4)
    static let primaryGradientEnd = Color(red: 0.2, green: 0.1, blue: 0.3)
    
    static let cardBackground = Color(.systemGray6)
    static let cardBackgroundDark = Color(.systemGray5)
}

// MARK: - Int Extensions

extension Int {
    /// Format lap number with ordinal suffix (1st, 2nd, 3rd, etc.)
    func ordinalString() -> String {
        let suffix: String
        switch self % 10 {
        case 1 where self % 100 != 11:
            suffix = "st"
        case 2 where self % 100 != 12:
            suffix = "nd"
        case 3 where self % 100 != 13:
            suffix = "rd"
        default:
            suffix = "th"
        }
        return "\(self)\(suffix)"
    }
}

// MARK: - String Extensions

extension String {
    /// Validate email format
    var isValidEmail: Bool {
        let emailRegex = "[A-Z0-9a-z._%+-]+@[A-Za-z0-9.-]+\\.[A-Za-z]{2,64}"
        let predicate = NSPredicate(format: "SELF MATCHES %@", emailRegex)
        return predicate.evaluate(with: self)
    }
    
    /// Trim whitespace and newlines
    var trimmed: String {
        self.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
