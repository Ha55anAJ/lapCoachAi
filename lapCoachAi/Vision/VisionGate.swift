// VisionGate.swift
// LapCoachAI (SP6) — pure cleanup for VLM output: strip the boilerplate preamble VLMs like to open
// with ("The image shows…"), flatten newlines, and collapse runs of whitespace so the observation
// renders as one tight sentence in the card.

import Foundation

enum VisionGate {
    private static let preambles = [
        "the image shows", "this image shows", "the frame shows", "this frame shows",
        "in this frame,", "in the image,", "in the frame,", "the photo shows"
    ]

    static func clean(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)

        let lower = s.lowercased()
        for p in preambles where lower.hasPrefix(p) {
            s = String(s.dropFirst(p.count))
                .trimmingCharacters(in: CharacterSet(charactersIn: " ,"))
                .capitalizedFirstLetter()
            break
        }

        s = s.split(whereSeparator: { $0 == "\n" || $0 == "\r" }).joined(separator: " ")
        while s.contains("  ") { s = s.replacingOccurrences(of: "  ", with: " ") }
        return s.trimmingCharacters(in: .whitespaces)
    }
}

private extension String {
    func capitalizedFirstLetter() -> String {
        isEmpty ? self : prefix(1).uppercased() + dropFirst()
    }
}
