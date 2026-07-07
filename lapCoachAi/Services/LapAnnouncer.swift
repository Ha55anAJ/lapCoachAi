// LapAnnouncer.swift
// LapCoachAI — voice lap coach: speaks each completed lap (time + delta vs best) so the driver never
// looks at the phone. LapPhraseBuilder is pure (unit-tested); LapAnnouncer wraps AVSpeechSynthesizer
// and ducks other audio while speaking.

import Foundation
import AVFoundation
import UIKit

enum LapPhraseBuilder {
    /// Spoken phrase for a completed lap.
    /// - Parameters:
    ///   - number: 1-based lap number.
    ///   - lapTime: this lap, seconds.
    ///   - previousBest: best BEFORE this lap (0 when none).
    static func phrase(number: Int, lapTime: TimeInterval, previousBest: TimeInterval) -> String {
        let time = spokenTime(lapTime)
        guard previousBest > 0 else { return "Lap \(number). \(time)." }

        let delta = lapTime - previousBest
        if delta <= 0 {
            return "Lap \(number). \(time). New best!"
        }
        return "Lap \(number). \(time). \(spokenDelta(delta)) off your best."
    }

    /// 41.8 → "41.8 seconds"; 95.32 → "1 minute 35.3"
    static func spokenTime(_ t: TimeInterval) -> String {
        guard t >= 60 else { return "\(oneDecimal(t)) seconds" }
        let minutes = Int(t) / 60
        let seconds = t - Double(minutes * 60)
        return "\(minutes) minute\(minutes == 1 ? "" : "s") \(oneDecimal(seconds))"
    }

    /// 0.43 → "4 tenths"; 0.1 → "1 tenth"; 1.6 → "1.6 seconds"
    static func spokenDelta(_ d: TimeInterval) -> String {
        if d < 0.95 {
            let tenths = max(1, Int((d * 10).rounded()))
            return "\(tenths) tenth\(tenths == 1 ? "" : "s")"
        }
        return "\(oneDecimal(d)) seconds"
    }

    private static func oneDecimal(_ v: Double) -> String {
        String(format: "%.1f", v)
    }
}

@MainActor
final class LapAnnouncer {
    static let shared = LapAnnouncer()
    private let synth = AVSpeechSynthesizer()
    private let haptics = UINotificationFeedbackGenerator()

    /// Speak a completed lap and pulse haptics (success for a new best).
    func announceLap(number: Int, lapTime: TimeInterval, previousBest: TimeInterval) {
        let isNewBest = previousBest <= 0 || lapTime <= previousBest
        haptics.notificationOccurred(isNewBest ? .success : .warning)
        speak(LapPhraseBuilder.phrase(number: number, lapTime: lapTime, previousBest: previousBest))
    }

    private func speak(_ text: String) {
        // Duck music/nav audio while the coach talks; failures here must never touch a run.
        try? AVAudioSession.sharedInstance().setCategory(.playback, options: [.duckOthers, .mixWithOthers])
        try? AVAudioSession.sharedInstance().setActive(true)
        let utterance = AVSpeechUtterance(string: text)
        utterance.rate = 0.52
        synth.speak(utterance)
    }
}
