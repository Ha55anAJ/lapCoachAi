// NIMCoachNarrator.swift
// LapCoachAI (SP4) — NIM-phrased tips with the numeral-validation grounding gate. The app renders numbers
// from evidence; the LLM writes one sentence per finding; any ungrounded numeral → template phrasing. §5.2.

import Foundation

enum GroundingGate {
    /// True unless `phrasing` contains a numeric run (a run with at least one digit) that is not one of the
    /// finding's evidence values. Stray periods (sentence ends) are not numbers and never fail the gate.
    static func isGrounded(_ phrasing: String, evidence: [Evidence]) -> Bool {
        let allowed = Set(evidence.flatMap { e -> [String] in
            let v = e.value
            return [String(Int(v.rounded())), String(v), String(format: "%.1f", v), String(format: "%.2f", v)]
        })
        var run = ""
        func flush() -> Bool {
            defer { run = "" }
            guard run.contains(where: { $0.isNumber }) else { return true }   // stray '.' etc.
            var norm = run
            while norm.hasSuffix(".") { norm = String(norm.dropLast()) }
            while norm.hasPrefix(".") { norm = String(norm.dropFirst()) }
            if allowed.contains(norm) { return true }
            if let d = Double(norm), allowed.contains(String(Int(d.rounded()))) { return true }
            return false
        }
        for ch in phrasing {
            if ch.isNumber || ch == "." { run.append(ch) }
            else if !flush() { return false }
        }
        return flush()
    }
}

struct NIMCoachNarrator: CoachNarrator {
    let client: NIMClient
    private let template = TemplateCoachNarrator()

    init(client: NIMClient) { self.client = client }

    func narrate(_ findings: [CoachingFinding], context: CoachContext) async -> [CoachTip] {
        let fallback = await template.narrate(findings, context: context)
        let system = "You are a concise, expert karting driving coach. For each finding, write ONE short " +
            "coaching sentence. Use ONLY the given facts. Do NOT state any number, distance, speed, or " +
            "percentage. Return a JSON array of strings, one per finding, in order."
        let user = findings.enumerated().map { (i, f) in
            "\(i + 1). Turn \(f.cornerIndex + 1), \(f.kind.rawValue): " +
            f.evidence.map { "\($0.label) \($0.value)\($0.unit)" }.joined(separator: ", ")
        }.joined(separator: "\n")

        guard let raw = try? await client.complete(system: system, user: user),
              let data = raw.data(using: .utf8),
              let lines = try? JSONDecoder().decode([String].self, from: data),
              lines.count == findings.count else {
            return fallback   // offline / refusal / wrong count → all template
        }
        return findings.enumerated().map { (i, f) in
            let line = lines[i].trimmingCharacters(in: .whitespacesAndNewlines)
            if !line.isEmpty, GroundingGate.isGrounded(line, evidence: f.evidence) {
                return CoachTip(cornerIndex: f.cornerIndex, kind: f.kind,
                                headline: CoachHeadline.make(f), phrasing: line, source: .ai)
            }
            return fallback[i]   // ungrounded → template
        }
    }
}
