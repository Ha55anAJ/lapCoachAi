# Coaching Loop (SP4) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax.

**Goal:** Turn the SP3 analysis into grounded coaching — ranked per-corner tips (deterministic facts phrased by NVIDIA NIM, offline template fallback), a persisted per-session snapshot, a pre-session briefing, and per-corner progress trends.

**Architecture:** Pure `CoachingAnalyzer` (SP3 outputs → grounded findings) → `CoachNarrator` (template floor + `NIMCoachNarrator` with a numeral-validation gate) → `CoachingViewModel` upserts a unique `CoachingSession` (SwiftData) → `ProgressTracker` (pure) trends across sessions → SwiftUI coaching / briefing / progress screens. Every displayed number is app-rendered from finding evidence; the LLM only writes words, validated.

**Tech Stack:** Swift 5 (iOS 26), SwiftData, URLSession (OpenAI-compatible NIM), SwiftUI + Charts, Swift Testing.

**Spec:** `docs/superpowers/specs/2026-07-06-coaching-loop-design.md`.

## Global Constraints

- iOS 26; Swift 5; `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor`. Don't mark units `nonisolated` (they touch default-MainActor types); pure units take plain values and default to MainActor like the SP3 units.
- New `.swift` under `lapCoachAi/` / `lapCoachAiTests/` auto-include — no `project.pbxproj` edits. Swift Testing only. SourceKit "No such module 'Testing'" / "Cannot find type X" are false positives outside `xcodebuild`.
- Per-suite `-only-testing` foreground runs (full-suite background runs can exceed the runner limit). Test: `xcodebuild test -scheme lapCoachAi -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:lapCoachAiTests/<Suite>`.
- One commit per task, ending verbatim with:
  ```
  Co-Authored-By: Claude Opus 4.8 (1M context) <noreply@anthropic.com>
  Claude-Session: https://claude.ai/code/session_01DejydnvVGdmLnVzuChmdPB
  ```
- **Correctness rules the spec locked in:** (a) the app renders every number from finding evidence, the LLM only writes a sentence, and a **numeral-validation gate** replaces any ungrounded phrasing with the template; (b) grip/G findings only when `cornerDynamics.confidence == .ok`; (c) `CoachingSession` is `@Attribute(.unique)` on `sessionId` (upsert, no duplicates); (d) all `CoachingStore` queries filter by `userId`; (e) **before any NIM key is written, a repo `.gitignore` must ignore `NIMConfig.plist` (verified with `git check-ignore`)**.
- **No NIM key needed to build/test:** the client is protocol-injected and `URLProtocol`-mocked; absent config → template path. The real key drops into the gitignored plist on-device later.

## Frozen SP3 interfaces this plan consumes (already in the module — do NOT redefine)

```swift
struct Corner { var index: Int; var side: CornerSide; var entryS, apexS, exitS: Double
  var apexRadius: Double?; var minSpeed, minSpeedS: Double; var radiusConfidence: RadiusConfidence; var resolution: CornerResolution }
enum GConfidence { case ok, low }
struct Braking { var cornerIndex: Int; var onsetS, peakDecelG, peakDecelS, brakeDurationS: Double; var confidence: GConfidence }
struct CornerDynamics { var cornerIndex: Int; var entryLonG: Double?; var apexLatG, peakLatG: Double
  var braking: Braking?; var peakGripUsage: Double?; var gripLeft: Double?; var confidence: GConfidence }
struct CornerBest { var cornerIndex: Int; var bestMinSpeed: Double; var bestMinSpeedLap: Int; var fastestTime: Double?; var fastestTimeLap: Int? }
// SessionAnalysisViewModel (@MainActor) publishes: corners:[Corner], cornerDynamics:[CornerDynamics],
//   cornerBests:[CornerBest], couplingConfidence:GConfidence; func perCornerDeltas() -> [Double] (aligned to corners order).
// LapSession { id: UUID; trackId: UUID?; trackName: String; date: Date; userId: String? }
// PersistenceController.shared.container ; Schema is defined in lapCoachAi/Utilities/Persistence.swift (two Schema([...]) arrays).
```

---

### Task 1: `CoachingAnalyzer` — SP3 outputs → grounded findings

**Files:** Create `lapCoachAi/Coaching/CoachingModels.swift`, `lapCoachAi/Coaching/CoachingAnalyzer.swift`; Test `lapCoachAiTests/CoachingAnalyzerTests.swift`.

**Interfaces — Produces:**
```swift
enum FindingKind: String, Codable, Equatable { case lowMinSpeed, gripUnused, biggestLoss, brakingTooEarly }
struct Evidence: Codable, Equatable { var label: String; var value: Double; var unit: String }
struct CoachingFinding: Equatable { var cornerIndex: Int; var kind: FindingKind; var timeLostS: Double
  var evidence: [Evidence]; var confidence: GConfidence }
enum CoachingAnalyzer {
  static func analyze(corners: [Corner], cornerDynamics: [CornerDynamics], cornerBests: [CornerBest],
                      perCornerDeltas: [Double], couplingConfidence: GConfidence,
                      minMinSpeedDeficit: Double = 0.5, minGripLeft: Double = 0.15,
                      minLossS: Double = 0.1, topN: Int = 5) -> [CoachingFinding]
}
```

- [ ] **Step 1: Write the failing test** `CoachingAnalyzerTests.swift`:
```swift
import Testing
@testable import lapCoachAi

@Suite struct CoachingAnalyzerTests {
    private func corner(_ i: Int, minSpeed: Double) -> Corner {
        Corner(index: i, side: .right, entryS: Double(i)*100, apexS: Double(i)*100+20, exitS: Double(i)*100+40,
               apexRadius: 40, minSpeed: minSpeed, minSpeedS: Double(i)*100+20, radiusConfidence: .ok, resolution: .ok)
    }
    private func dyn(_ i: Int, gripLeft: Double?, conf: GConfidence) -> CornerDynamics {
        CornerDynamics(cornerIndex: i, entryLonG: -0.3, apexLatG: -0.6, peakLatG: 0.6, braking: nil,
                       peakGripUsage: gripLeft.map { 1 - $0 }, gripLeft: gripLeft, confidence: conf)
    }
    private func best(_ i: Int, bestMin: Double) -> CornerBest {
        CornerBest(cornerIndex: i, bestMinSpeed: bestMin, bestMinSpeedLap: 2, fastestTime: 2.0, fastestTimeLap: 2)
    }

    @Test func lowMinSpeedFiresOnDeficit() {
        let f = CoachingAnalyzer.analyze(corners: [corner(0, minSpeed: 15)],
                                         cornerDynamics: [dyn(0, gripLeft: nil, conf: .ok)],
                                         cornerBests: [best(0, bestMin: 18)], perCornerDeltas: [0.3],
                                         couplingConfidence: .ok)
        #expect(f.contains { $0.kind == .lowMinSpeed && $0.cornerIndex == 0 })
    }

    @Test func gripUnusedGatedOnConfidence() {
        // gripLeft 0.3 but low confidence → no grip finding.
        let low = CoachingAnalyzer.analyze(corners: [corner(0, minSpeed: 15)],
                                           cornerDynamics: [dyn(0, gripLeft: 0.3, conf: .low)],
                                           cornerBests: [best(0, bestMin: 15)], perCornerDeltas: [0.0],
                                           couplingConfidence: .low)
        #expect(!low.contains { $0.kind == .gripUnused })
        // same but confident → grip finding present.
        let ok = CoachingAnalyzer.analyze(corners: [corner(0, minSpeed: 15)],
                                          cornerDynamics: [dyn(0, gripLeft: 0.3, conf: .ok)],
                                          cornerBests: [best(0, bestMin: 15)], perCornerDeltas: [0.0],
                                          couplingConfidence: .ok)
        #expect(ok.contains { $0.kind == .gripUnused })
    }

    @Test func rankedByTimeLostAndCappedAtTopN() {
        let corners = (0..<8).map { corner($0, minSpeed: 10) }
        let dyns = (0..<8).map { dyn($0, gripLeft: nil, conf: .ok) }
        let bests = (0..<8).map { best($0, bestMin: 14) }
        let deltas = (0..<8).map { Double($0) * 0.1 }   // increasing loss
        let f = CoachingAnalyzer.analyze(corners: corners, cornerDynamics: dyns, cornerBests: bests,
                                         perCornerDeltas: deltas, couplingConfidence: .ok, topN: 3)
        #expect(f.count <= 3)
        #expect(f.first!.timeLostS >= f.last!.timeLostS)   // sorted desc
    }

    @Test func singleLapNoDeficitYieldsNoMinSpeedFinding() {
        // bestMinSpeed == own minSpeed (single lap) → no lowMinSpeed; delta 0 → no biggestLoss.
        let f = CoachingAnalyzer.analyze(corners: [corner(0, minSpeed: 15)],
                                         cornerDynamics: [dyn(0, gripLeft: nil, conf: .ok)],
                                         cornerBests: [best(0, bestMin: 15)], perCornerDeltas: [0.0],
                                         couplingConfidence: .ok)
        #expect(f.isEmpty)
    }
}
```

- [ ] **Step 2: Run → FAIL** (`-only-testing:lapCoachAiTests/CoachingAnalyzerTests`).

- [ ] **Step 3: Create `CoachingModels.swift`**
```swift
// CoachingModels.swift
// LapCoachAI (SP4) — grounded coaching finding types. Evidence is the ONLY source of displayed numbers.
import Foundation

enum FindingKind: String, Codable, Equatable { case lowMinSpeed, gripUnused, biggestLoss, brakingTooEarly }
struct Evidence: Codable, Equatable { var label: String; var value: Double; var unit: String }
struct CoachingFinding: Equatable {
    var cornerIndex: Int
    var kind: FindingKind
    var timeLostS: Double
    var evidence: [Evidence]
    var confidence: GConfidence
}
```

- [ ] **Step 4: Create `CoachingAnalyzer.swift`**
```swift
// CoachingAnalyzer.swift
// LapCoachAI (SP4) — deterministic rules over SP3 outputs → ranked grounded findings. Spec §5.1.
import Foundation

enum CoachingAnalyzer {
    static func analyze(corners: [Corner], cornerDynamics: [CornerDynamics], cornerBests: [CornerBest],
                        perCornerDeltas: [Double], couplingConfidence: GConfidence,
                        minMinSpeedDeficit: Double = 0.5, minGripLeft: Double = 0.15,
                        minLossS: Double = 0.1, topN: Int = 5) -> [CoachingFinding] {
        var out: [CoachingFinding] = []
        for (i, c) in corners.enumerated() {
            let delta = i < perCornerDeltas.count ? perCornerDeltas[i] : 0
            let dyn = cornerDynamics.first { $0.cornerIndex == c.index }
            let best = cornerBests.first { $0.cornerIndex == c.index }
            let conf = dyn?.confidence ?? .ok
            let lost = max(delta, 0)

            if let best, best.bestMinSpeed - c.minSpeed > minMinSpeedDeficit {
                out.append(CoachingFinding(cornerIndex: c.index, kind: .lowMinSpeed, timeLostS: lost,
                    evidence: [Evidence(label: "min speed", value: (c.minSpeed * 3.6).rounded(), unit: "km/h"),
                               Evidence(label: "your best", value: (best.bestMinSpeed * 3.6).rounded(), unit: "km/h")],
                    confidence: conf))
            }
            if conf == .ok, let gl = dyn?.gripLeft, gl > minGripLeft {
                out.append(CoachingFinding(cornerIndex: c.index, kind: .gripUnused, timeLostS: lost,
                    evidence: [Evidence(label: "grip unused", value: (gl * 100).rounded(), unit: "%")], confidence: .ok))
            }
            if delta > minLossS {
                out.append(CoachingFinding(cornerIndex: c.index, kind: .biggestLoss, timeLostS: delta,
                    evidence: [Evidence(label: "time lost", value: (delta * 100).rounded() / 100, unit: "s")], confidence: conf))
            }
        }
        return Array(out.sorted { $0.timeLostS > $1.timeLostS }.prefix(topN))
    }
}
```

- [ ] **Step 5: Run → PASS.** **Step 6: Commit** (`git add lapCoachAi/Coaching/CoachingModels.swift lapCoachAi/Coaching/CoachingAnalyzer.swift lapCoachAiTests/CoachingAnalyzerTests.swift`, message `feat(coaching): CoachingAnalyzer — SP3 outputs → ranked grounded findings`).

---

### Task 2: `CoachNarrator` protocol + `TemplateCoachNarrator` (offline floor)

**Files:** Create `lapCoachAi/Coaching/CoachNarrator.swift`; Test `lapCoachAiTests/TemplateCoachNarratorTests.swift`.

**Interfaces — Produces:**
```swift
struct CoachTip: Equatable, Codable { var cornerIndex: Int?; var kind: FindingKind
  var headline: String; var phrasing: String; var source: TipSource }
enum TipSource: String, Codable, Equatable { case ai, template }
struct CoachContext: Equatable { var trackName: String }
protocol CoachNarrator { func narrate(_ findings: [CoachingFinding], context: CoachContext) async -> [CoachTip] }
enum CoachHeadline { static func make(_ f: CoachingFinding) -> String }   // app-rendered numbers
struct TemplateCoachNarrator: CoachNarrator { }
```

- [ ] **Step 1: Write the failing test** `TemplateCoachNarratorTests.swift`:
```swift
import Testing
@testable import lapCoachAi

@Suite struct TemplateCoachNarratorTests {
    private func f(_ kind: FindingKind, _ ev: [Evidence]) -> CoachingFinding {
        CoachingFinding(cornerIndex: 2, kind: kind, timeLostS: 0.4, evidence: ev, confidence: .ok)
    }
    @Test func headlineRendersNumbersFromEvidence() {
        let h = CoachHeadline.make(f(.lowMinSpeed, [Evidence(label: "min speed", value: 54, unit: "km/h"),
                                                    Evidence(label: "your best", value: 61, unit: "km/h")]))
        #expect(h.contains("Turn 3"))     // cornerIndex 2 → Turn 3
        #expect(h.contains("54") && h.contains("61"))
    }
    @Test func templateNarrationIsOfflineAndSourced() async {
        let tips = await TemplateCoachNarrator().narrate(
            [f(.gripUnused, [Evidence(label: "grip unused", value: 22, unit: "%")])],
            context: CoachContext(trackName: "Test"))
        #expect(tips.count == 1)
        #expect(tips[0].source == .template)
        #expect(!tips[0].phrasing.isEmpty)
        #expect(tips[0].headline.contains("Turn 3"))
    }
}
```

- [ ] **Step 2: Run → FAIL.**

- [ ] **Step 3: Create `CoachNarrator.swift`**
```swift
// CoachNarrator.swift
// LapCoachAI (SP4) — tip types, the app-rendered headline (numbers come from evidence, never the LLM),
// and the deterministic offline TemplateCoachNarrator (the always-available floor). Spec §5.2.
import Foundation

enum TipSource: String, Codable, Equatable { case ai, template }
struct CoachTip: Equatable, Codable {
    var cornerIndex: Int?; var kind: FindingKind
    var headline: String; var phrasing: String; var source: TipSource
}
struct CoachContext: Equatable { var trackName: String }

protocol CoachNarrator { func narrate(_ findings: [CoachingFinding], context: CoachContext) async -> [CoachTip] }

/// App-rendered headline — the only place numbers reach the UI, straight from finding evidence.
enum CoachHeadline {
    static func make(_ f: CoachingFinding) -> String {
        let turn = "Turn \(f.cornerIndex + 1)"
        let parts = f.evidence.map { e -> String in
            let v = e.value == e.value.rounded() ? String(Int(e.value)) : String(e.value)
            return "\(v) \(e.unit)"
        }
        return ([turn] + parts).joined(separator: " · ")
    }
}

/// Deterministic per-kind phrasing, filled from evidence. Offline, and the fallback when NIM phrasing
/// fails the grounding gate. Contains no numerals in the sentence (numbers live in the headline).
struct TemplateCoachNarrator: CoachNarrator {
    func narrate(_ findings: [CoachingFinding], context: CoachContext) async -> [CoachTip] {
        findings.map { f in
            CoachTip(cornerIndex: f.cornerIndex, kind: f.kind,
                     headline: CoachHeadline.make(f), phrasing: Self.phrase(f.kind), source: .template)
        }
    }
    static func phrase(_ kind: FindingKind) -> String {
        switch kind {
        case .lowMinSpeed:     return "Carry more entry speed here — you're slower through this corner than your best."
        case .gripUnused:      return "You have grip in hand here — commit more through the middle of the corner."
        case .biggestLoss:     return "This is where you're losing the most time — focus your next run here."
        case .brakingTooEarly: return "You're on the brakes early — trail in later and let the car roll."
        }
    }
}
```

- [ ] **Step 4: Run → PASS. Step 5: Commit** (`feat(coaching): CoachNarrator protocol + app-rendered headline + offline TemplateCoachNarrator`).

---

### Task 3: `NIMClient` + `NvidiaNIMClient` + `NIMConfig` (+ key-safety gitignore)

**Files:** Create `lapCoachAi/Coaching/NIMClient.swift`; create repo `.gitignore` + `lapCoachAi/NIMConfig.example.plist`; Test `lapCoachAiTests/NIMClientTests.swift`.

**Interfaces — Produces:**
```swift
struct NIMConfig: Equatable { var baseURL: String; var apiKey: String; var model: String
  static func load() -> NIMConfig?      // from gitignored NIMConfig.plist; nil when absent
}
protocol NIMClient { func complete(system: String, user: String) async throws -> String }
struct NvidiaNIMClient: NIMClient { init(config: NIMConfig, session: URLSession) }
enum NIMError: Error { case badStatus(Int); case decode; case noContent }
```

- [ ] **Step 1: Key safety FIRST — create the gitignore and verify, before any config file exists.**
```bash
cd /Users/hassan/Developer/lapCoachAi
printf '%s\n' 'NIMConfig.plist' 'lapCoachAi/NIMConfig.plist' '.DS_Store' '*.xcuserstate' > .gitignore
git check-ignore lapCoachAi/NIMConfig.plist   # MUST print the path (exit 0). If not, stop and fix .gitignore.
```
Expected: `lapCoachAi/NIMConfig.plist` printed. (No real key file is created here — only the ignore rule + the committed example below.)

- [ ] **Step 2: Write the failing test** `NIMClientTests.swift` (mocks the network via `URLProtocol`):
```swift
import Testing
import Foundation
@testable import lapCoachAi

final class MockURLProtocol: URLProtocol {
    static var responder: ((URLRequest) -> (Int, Data))?
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for r: URLRequest) -> URLRequest { r }
    override func startLoading() {
        let (code, data) = MockURLProtocol.responder?(request) ?? (500, Data())
        let resp = HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@Suite struct NIMClientTests {
    private func mockSession() -> URLSession {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [MockURLProtocol.self]
        return URLSession(configuration: cfg)
    }
    private let config = NIMConfig(baseURL: "https://x/v1", apiKey: "k", model: "m")

    @Test func parsesContentFromOpenAIShape() async throws {
        MockURLProtocol.responder = { _ in
            (200, #"{"choices":[{"message":{"content":"hello coach"}}]}"#.data(using: .utf8)!)
        }
        let out = try await NvidiaNIMClient(config: config, session: mockSession())
            .complete(system: "s", user: "u")
        #expect(out == "hello coach")
    }
    @Test func nonThrows() async {
        MockURLProtocol.responder = { _ in (503, Data()) }
        await #expect(throws: (any Error).self) {
            _ = try await NvidiaNIMClient(config: config, session: mockSession()).complete(system: "s", user: "u")
        }
    }
}
```

- [ ] **Step 3: Create `NIMClient.swift`**
```swift
// NIMClient.swift
// LapCoachAI (SP4) — NVIDIA NIM (OpenAI-compatible) chat client. Injectable URLSession; short timeout so
// the template fallback kicks in promptly. Config loads from a GITIGNORED plist; absent → nil → no network.
import Foundation

struct NIMConfig: Equatable {
    var baseURL: String; var apiKey: String; var model: String
    static func load(bundle: Bundle = .main) -> NIMConfig? {
        guard let url = bundle.url(forResource: "NIMConfig", withExtension: "plist"),
              let d = try? Data(contentsOf: url),
              let p = try? PropertyListSerialization.propertyList(from: d, format: nil) as? [String: Any],
              let base = p["baseURL"] as? String, let key = p["apiKey"] as? String, let model = p["model"] as? String,
              !key.isEmpty else { return nil }
        return NIMConfig(baseURL: base, apiKey: key, model: model)
    }
}

enum NIMError: Error { case badStatus(Int); case decode; case noContent }

protocol NIMClient { func complete(system: String, user: String) async throws -> String }

struct NvidiaNIMClient: NIMClient {
    let config: NIMConfig
    let session: URLSession
    init(config: NIMConfig, session: URLSession = .shared) { self.config = config; self.session = session }

    func complete(system: String, user: String) async throws -> String {
        var req = URLRequest(url: URL(string: config.baseURL + "/chat/completions")!)
        req.httpMethod = "POST"
        req.timeoutInterval = 8
        req.setValue("Bearer \(config.apiKey)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body: [String: Any] = ["model": config.model, "temperature": 0.4, "max_tokens": 400,
            "messages": [["role": "system", "content": system], ["role": "user", "content": user]]]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse, http.statusCode == 200 else {
            throw NIMError.badStatus((resp as? HTTPURLResponse)?.statusCode ?? -1)
        }
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = obj["choices"] as? [[String: Any]],
              let msg = choices.first?["message"] as? [String: Any],
              let content = msg["content"] as? String else { throw NIMError.decode }
        guard !content.isEmpty else { throw NIMError.noContent }
        return content
    }
}
```

- [ ] **Step 4: Create the committed example** `lapCoachAi/NIMConfig.example.plist` (no secret):
```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>baseURL</key><string>https://integrate.api.nvidia.com/v1</string>
  <key>apiKey</key><string></string>
  <key>model</key><string>meta/llama-3.1-70b-instruct</string>
</dict></plist>
```

- [ ] **Step 5: Run → PASS. Step 6: Commit** (`git add lapCoachAi/Coaching/NIMClient.swift lapCoachAi/NIMConfig.example.plist .gitignore lapCoachAiTests/NIMClientTests.swift`; message `feat(coaching): NIMClient (OpenAI-compatible NVIDIA NIM) + gitignored config`). Verify with `git status` that **no `NIMConfig.plist`** is staged.

---

### Task 4: `NIMCoachNarrator` + the numeral-validation grounding gate

**Files:** Create `lapCoachAi/Coaching/NIMCoachNarrator.swift`; Test `lapCoachAiTests/GroundingGateTests.swift`.

**Interfaces — Produces:**
```swift
enum GroundingGate { static func isGrounded(_ phrasing: String, evidence: [Evidence]) -> Bool }
struct NIMCoachNarrator: CoachNarrator { init(client: NIMClient) }
```
`isGrounded`: false if `phrasing` contains any numeral run not present among the evidence values (stringified, tolerant of the rounded integer/decimal forms). `NIMCoachNarrator.narrate` asks the client for one sentence per finding; for each, if the response is missing or fails `isGrounded`, that tip uses the template phrasing (`.template`), else `.ai`.

- [ ] **Step 1: Write the failing test** `GroundingGateTests.swift`:
```swift
import Testing
@testable import lapCoachAi

@Suite struct GroundingGateTests {
    private let ev = [Evidence(label: "grip unused", value: 22, unit: "%")]

    @Test func numberlessPhrasingIsGrounded() {
        #expect(GroundingGate.isGrounded("Commit more through the middle of the corner.", evidence: ev))
    }
    @Test func groundedNumberIsAllowed() {
        #expect(GroundingGate.isGrounded("You left 22% of grip on the table.", evidence: ev))
    }
    @Test func ungroundedNumberIsRejected() {
        #expect(!GroundingGate.isGrounded("Brake 15 metres later into this corner.", evidence: ev))
    }

    private struct FakeClient: NIMClient {
        let text: String
        func complete(system: String, user: String) async throws -> String { text }
    }
    private func finding() -> CoachingFinding {
        CoachingFinding(cornerIndex: 1, kind: .gripUnused, timeLostS: 0.3, evidence: ev, confidence: .ok)
    }

    @Test func narratorKeepsGroundedAILineElseFallsBackToTemplate() async {
        // One sentence per finding, JSON array of strings.
        let good = NIMCoachNarrator(client: FakeClient(text: #"["Commit more here."]"#))
        let t1 = await good.narrate([finding()], context: CoachContext(trackName: "T"))
        #expect(t1[0].source == .ai)

        let bad = NIMCoachNarrator(client: FakeClient(text: #"["Brake 15 metres later."]"#))
        let t2 = await bad.narrate([finding()], context: CoachContext(trackName: "T"))
        #expect(t2[0].source == .template)          // ungrounded numeral → template
    }
}
```

- [ ] **Step 2: Run → FAIL.**

- [ ] **Step 3: Create `NIMCoachNarrator.swift`**
```swift
// NIMCoachNarrator.swift
// LapCoachAI (SP4) — NIM-phrased tips with the numeral-validation grounding gate. The app renders numbers
// from evidence; the LLM writes one sentence per finding; any ungrounded numeral → template phrasing. §5.2.
import Foundation

enum GroundingGate {
    static func isGrounded(_ phrasing: String, evidence: [Evidence]) -> Bool {
        let allowed = Set(evidence.flatMap { e -> [String] in
            let v = e.value
            return [String(Int(v.rounded())), String(v), String(format: "%.1f", v), String(format: "%.2f", v)]
        })
        // Every maximal digit run in the phrasing must be an allowed value.
        var run = ""
        for ch in phrasing + " " {
            if ch.isNumber || ch == "." { run.append(ch) }
            else {
                if !run.isEmpty {
                    let norm = run.hasSuffix(".") ? String(run.dropLast()) : run
                    if !allowed.contains(norm) && !allowed.contains(String(Int(Double(norm) ?? -1))) { return false }
                    run = ""
                }
            }
        }
        return true
    }
}

struct NIMCoachNarrator: CoachNarrator {
    let client: NIMClient
    private let template = TemplateCoachNarrator()

    func narrate(_ findings: [CoachingFinding], context: CoachContext) async -> [CoachTip] {
        let fallback = await template.narrate(findings, context: context)
        let system = "You are a concise, expert karting driving coach. For each finding, write ONE short " +
            "coaching sentence. Use ONLY the given facts. Do NOT state any number, distance, speed, or percentage. " +
            "Return a JSON array of strings, one per finding, in order."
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
```

- [ ] **Step 4: Run → PASS. Step 5: Commit** (`feat(coaching): NIMCoachNarrator + numeral-validation grounding gate`).

---

### Task 5: `CoachingSession` (SwiftData, unique) + `CoachingStore` + schema registration

**Files:** Create `lapCoachAi/Models/CoachingSession.swift`, `lapCoachAi/Coaching/CoachingStore.swift`; Modify `lapCoachAi/Utilities/Persistence.swift` (register in both `Schema([...])` arrays); Test `lapCoachAiTests/CoachingStoreTests.swift`.

**Interfaces — Produces:**
```swift
struct CornerMetric: Codable, Equatable { var cornerIndex: Int; var minSpeed: Double; var throughTimeS: Double
  var gripUsage: Double?; var timeDeltaS: Double; var apexRadius: Double?; var schemaTag: Int }
@Model final class CoachingSession { @Attribute(.unique) var sessionId: UUID; /* … */ }
struct CoachingStore { init(context: ModelContext)
  func upsert(sessionId: UUID, trackId: UUID?, userId: String?, date: Date, tips: [CoachTip], metrics: [CornerMetric])
  func latest(forTrack: UUID?, userId: String?) -> CoachingSession?
  func history(forTrack: UUID?, userId: String?) -> [CoachingSession] }
```

- [ ] **Step 1: Write the failing test** `CoachingStoreTests.swift`:
```swift
import Testing
import Foundation
import SwiftData
@testable import lapCoachAi

@MainActor
@Suite("CoachingStore", .serialized)
struct CoachingStoreTests {
    private func ctx() throws -> ModelContext {
        let schema = Schema([LapSession.self, LapData.self, TrackModel.self, TrackGate.self, CoachingSession.self])
        let c = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: true))
        return ModelContext(c)
    }
    private let track = UUID()
    private func tip() -> CoachTip { CoachTip(cornerIndex: 0, kind: .gripUnused, headline: "Turn 1", phrasing: "x", source: .template) }
    private func metric() -> CornerMetric { CornerMetric(cornerIndex: 0, minSpeed: 15, throughTimeS: 2, gripUsage: 0.8, timeDeltaS: 0.2, apexRadius: 40, schemaTag: 1) }

    @Test func upsertIsUniqueBySessionId() throws {
        let store = CoachingStore(context: try ctx())
        let sid = UUID()
        store.upsert(sessionId: sid, trackId: track, userId: "u", date: Date(), tips: [tip()], metrics: [metric()])
        store.upsert(sessionId: sid, trackId: track, userId: "u", date: Date(), tips: [tip(), tip()], metrics: [metric()])
        let hist = store.history(forTrack: track, userId: "u")
        #expect(hist.count == 1)                       // updated, not duplicated
    }
    @Test func queriesAreUserScoped() throws {
        let store = CoachingStore(context: try ctx())
        store.upsert(sessionId: UUID(), trackId: track, userId: "a", date: Date(), tips: [tip()], metrics: [metric()])
        store.upsert(sessionId: UUID(), trackId: track, userId: "b", date: Date(), tips: [tip()], metrics: [metric()])
        #expect(store.history(forTrack: track, userId: "a").count == 1)
        #expect(store.latest(forTrack: track, userId: "b") != nil)
    }
}
```

- [ ] **Step 2: Run → FAIL.**

- [ ] **Step 3: Create `CoachingSession.swift`**
```swift
// CoachingSession.swift
// LapCoachAI (SP4) — persisted per-session coaching snapshot (the only persisted derived data).
// Unique by sessionId so re-analysis upserts. JSON blobs use a schemaTag for forward-compatible decode.
import Foundation
import SwiftData

struct CornerMetric: Codable, Equatable {
    var cornerIndex: Int; var minSpeed: Double; var throughTimeS: Double
    var gripUsage: Double?; var timeDeltaS: Double; var apexRadius: Double?; var schemaTag: Int = 1
}

@Model final class CoachingSession {
    @Attribute(.unique) var sessionId: UUID
    var id: UUID = UUID()
    var trackId: UUID?
    var date: Date = Date()
    var userId: String?
    var tipsJSON: String = "[]"
    var cornerMetricsJSON: String = "[]"

    init(sessionId: UUID, trackId: UUID?, date: Date, userId: String?, tipsJSON: String, cornerMetricsJSON: String) {
        self.sessionId = sessionId; self.trackId = trackId; self.date = date; self.userId = userId
        self.tipsJSON = tipsJSON; self.cornerMetricsJSON = cornerMetricsJSON
    }
}
```

- [ ] **Step 4: Create `CoachingStore.swift`**
```swift
// CoachingStore.swift
// LapCoachAI (SP4) — upsert-by-sessionId + userId-scoped latest/history. Spec §5.4.
import Foundation
import SwiftData

@MainActor
struct CoachingStore {
    let context: ModelContext
    init(context: ModelContext) { self.context = context }

    func upsert(sessionId: UUID, trackId: UUID?, userId: String?, date: Date, tips: [CoachTip], metrics: [CornerMetric]) {
        let tipsJSON = (try? String(data: JSONEncoder().encode(tips), encoding: .utf8) ?? "[]") ?? "[]"
        let metJSON = (try? String(data: JSONEncoder().encode(metrics), encoding: .utf8) ?? "[]") ?? "[]"
        let existing = try? context.fetch(FetchDescriptor<CoachingSession>(
            predicate: #Predicate { $0.sessionId == sessionId })).first
        if let row = existing {
            row.trackId = trackId; row.userId = userId; row.date = date
            row.tipsJSON = tipsJSON; row.cornerMetricsJSON = metJSON
        } else {
            context.insert(CoachingSession(sessionId: sessionId, trackId: trackId, date: date, userId: userId,
                                           tipsJSON: tipsJSON, cornerMetricsJSON: metJSON))
        }
        try? context.save()
    }

    func history(forTrack trackId: UUID?, userId: String?) -> [CoachingSession] {
        let all = (try? context.fetch(FetchDescriptor<CoachingSession>(
            sortBy: [SortDescriptor(\.date, order: .forward)]))) ?? []
        return all.filter { $0.trackId == trackId && $0.userId == userId }
    }
    func latest(forTrack trackId: UUID?, userId: String?) -> CoachingSession? {
        history(forTrack: trackId, userId: userId).last
    }
}
```
(Note: `#Predicate` on `UUID?`/`String?` can be finicky; the history filter is done in memory to stay robust, matching the SP-wide pattern.)

- [ ] **Step 5: Register the model** — in `lapCoachAi/Utilities/Persistence.swift`, add `CoachingSession.self` to **both** `Schema([...])` arrays (the `shared` container and the `preview` container).

- [ ] **Step 6: Run the store suite + build gate.** `-only-testing:lapCoachAiTests/CoachingStoreTests`, then `xcodebuild build ...`. Expected PASS + SUCCEEDED. **Step 7: Commit** (`feat(coaching): CoachingSession (unique) + CoachingStore + schema registration`).

---

### Task 6: `ProgressTracker` — per-corner trends across sessions

**Files:** Create `lapCoachAi/Coaching/ProgressTracker.swift`; Test `lapCoachAiTests/ProgressTrackerTests.swift`.

**Interfaces — Produces:**
```swift
struct CoachingSnapshot: Equatable { var date: Date; var corners: [CornerMetric] }
enum TrendMetric: String, Equatable { case minSpeed, throughTime, timeDelta }
struct CornerTrend: Equatable { var cornerIndex: Int; var metric: TrendMetric
  var values: [Double]; var improving: Bool; var deltaOverSpan: Double }
enum ProgressTracker {
  static func snapshots(_ sessions: [CoachingSession]) -> [CoachingSnapshot]   // decode blobs
  static func trends(_ snapshots: [CoachingSnapshot], metric: TrendMetric) -> [CornerTrend]
}
```

- [ ] **Step 1: Write the failing test** `ProgressTrackerTests.swift`:
```swift
import Testing
import Foundation
@testable import lapCoachAi

@Suite struct ProgressTrackerTests {
    private func snap(_ day: Double, _ minSpeed: Double) -> CoachingSnapshot {
        CoachingSnapshot(date: Date(timeIntervalSince1970: day * 86400),
                         corners: [CornerMetric(cornerIndex: 0, minSpeed: minSpeed, throughTimeS: 2,
                                                gripUsage: 0.8, timeDeltaS: 0, apexRadius: 40, schemaTag: 1)])
    }
    @Test func minSpeedImprovingAcrossSessions() {
        let t = ProgressTracker.trends([snap(1, 14), snap(2, 15), snap(3, 17)], metric: .minSpeed)
        #expect(t.count == 1)
        #expect(t[0].cornerIndex == 0)
        #expect(t[0].values == [14, 15, 17])
        #expect(t[0].improving)                    // min speed rising
        #expect(abs(t[0].deltaOverSpan - 3) < 1e-9)
    }
    @Test func throughTimeImprovingMeansGettingSmaller() {
        let a = CoachingSnapshot(date: Date(timeIntervalSince1970: 0), corners: [CornerMetric(cornerIndex: 0, minSpeed: 15, throughTimeS: 3, gripUsage: nil, timeDeltaS: 0, apexRadius: nil, schemaTag: 1)])
        let b = CoachingSnapshot(date: Date(timeIntervalSince1970: 86400), corners: [CornerMetric(cornerIndex: 0, minSpeed: 15, throughTimeS: 2.5, gripUsage: nil, timeDeltaS: 0, apexRadius: nil, schemaTag: 1)])
        let t = ProgressTracker.trends([a, b], metric: .throughTime)
        #expect(t[0].improving)                    // time falling = improving
    }
}
```

- [ ] **Step 2: Run → FAIL.**

- [ ] **Step 3: Create `ProgressTracker.swift`**
```swift
// ProgressTracker.swift
// LapCoachAI (SP4) — per-corner trends across decoded session snapshots. Spec §5.5.
import Foundation

struct CoachingSnapshot: Equatable { var date: Date; var corners: [CornerMetric] }
enum TrendMetric: String, Equatable { case minSpeed, throughTime, timeDelta }
struct CornerTrend: Equatable {
    var cornerIndex: Int; var metric: TrendMetric; var values: [Double]; var improving: Bool; var deltaOverSpan: Double
}

enum ProgressTracker {
    static func snapshots(_ sessions: [CoachingSession]) -> [CoachingSnapshot] {
        sessions.compactMap { s in
            guard let data = s.cornerMetricsJSON.data(using: .utf8),
                  let corners = try? JSONDecoder().decode([CornerMetric].self, from: data) else { return nil }
            return CoachingSnapshot(date: s.date, corners: corners)
        }.sorted { $0.date < $1.date }
    }

    static func trends(_ snapshots: [CoachingSnapshot], metric: TrendMetric) -> [CornerTrend] {
        let ordered = snapshots.sorted { $0.date < $1.date }
        let indices = Set(ordered.flatMap { $0.corners.map { $0.cornerIndex } }).sorted()
        return indices.compactMap { idx in
            let values = ordered.compactMap { snap -> Double? in
                guard let m = snap.corners.first(where: { $0.cornerIndex == idx }) else { return nil }
                switch metric {
                case .minSpeed: return m.minSpeed
                case .throughTime: return m.throughTimeS
                case .timeDelta: return m.timeDeltaS
                }
            }
            guard values.count >= 2, let first = values.first, let last = values.last else { return nil }
            let delta = last - first
            // For minSpeed higher is better; for time metrics lower is better.
            let improving = metric == .minSpeed ? delta > 0 : delta < 0
            return CornerTrend(cornerIndex: idx, metric: metric, values: values,
                               improving: improving, deltaOverSpan: delta)
        }
    }
}
```

- [ ] **Step 4: Run → PASS. Step 5: Commit** (`feat(coaching): ProgressTracker — per-corner trends across sessions`).

---

### Task 7: `CoachingViewModel` — analyze → narrate → upsert; briefing + progress

**Files:** Create `lapCoachAi/ViewModels/CoachingViewModel.swift`; Test `lapCoachAiTests/CoachingViewModelTests.swift`.

**Interfaces — Produces:**
```swift
@MainActor final class CoachingViewModel: ObservableObject {
  @Published private(set) var tips: [CoachTip]
  init(container: ModelContainer, narrator: CoachNarrator)   // narrator injected (NIM or template)
  func generate(session: LapSession, corners: [Corner], cornerDynamics: [CornerDynamics],
                cornerBests: [CornerBest], perCornerDeltas: [Double], couplingConfidence: GConfidence) async
  func briefing(forTrack: UUID?, userId: String?) -> [CoachTip]
  func progress(forTrack: UUID?, userId: String?, metric: TrendMetric) -> [CornerTrend]
}
```
`generate` runs `CoachingAnalyzer` → `narrator.narrate` → publishes `tips` and upserts a `CoachingSession` (metrics built from the SP3 inputs). `briefing` decodes `latest`'s tips; `progress` runs `ProgressTracker` over `history`.

- [ ] **Step 1: Write the failing test** `CoachingViewModelTests.swift` — in-memory container (schema incl. `CoachingSession`), inject `TemplateCoachNarrator()`; build a synthetic `LapSession` + a couple corners/dynamics/bests; call `generate`, assert `tips` non-empty and one `CoachingSession` persisted; call `generate` again, assert still one row (upsert); `briefing` returns the tips. (Mirror `CoachingStoreTests` container setup; `LapSession` init as in `SessionAnalysisViewModelTests`.)

- [ ] **Step 2: Run → FAIL. Step 3: Implement** `CoachingViewModel` per the interface (analyzer + narrator + `CoachingStore.upsert`; build `[CornerMetric]` from corners/dynamics/bests/deltas; `briefing` JSON-decodes `latest`'s `tipsJSON`; `progress` = `ProgressTracker.trends(ProgressTracker.snapshots(history), metric:)`). **Step 4: Run → PASS. Step 5: Commit** (`feat(coaching): CoachingViewModel — analyze, narrate, upsert; briefing + progress`).

---

### Task 8: Views — Coaching screen, pre-session briefing, progress

**Files:** Create `lapCoachAi/Views/CoachingView.swift`, `lapCoachAi/Views/ProgressView.swift`, `lapCoachAi/Views/PreSessionBriefingView.swift`; Modify `lapCoachAi/Views/SessionMapView.swift` (a "Coaching" section/link) and `lapCoachAi/Views/RecordSessionView.swift` (briefing card); Test `lapCoachAiTests/CoachTipRowTests.swift` (pure row formatter).

- [ ] **Step 1:** Pure `CoachTipRowModel { title, body, isAI }` + `make(_ tip:)`; test that headline → title, phrasing → body, `source == .ai` → isAI. Run → FAIL.
- [ ] **Step 2–3:** Implement the row model + `CoachingView` (list of tips with headline + phrasing + an "offline tips" note when any `.template`), `ProgressView` (per-corner trend lines via Swift Charts from `CornerTrend.values`), `PreSessionBriefingView` (compact card of last session's top tips). Wire `CoachingView` from `SessionMapView` (a "Coaching" `NavigationLink`, built from the VM's SP3 outputs + a `CoachingViewModel(container:, narrator: NIMConfig.load().map { NIMCoachNarrator(client: NvidiaNIMClient(config: $0)) } ?? TemplateCoachNarrator())`), and the briefing card into `RecordSessionView`.
- [ ] **Step 4:** Run `-only-testing:lapCoachAiTests/CoachTipRowTests`, then `xcodebuild build`. Expected PASS + SUCCEEDED.
- [ ] **Step 5: Full SP4 + regression sweep** (per-suite): `CoachingAnalyzerTests`, `TemplateCoachNarratorTests`, `NIMClientTests`, `GroundingGateTests`, `CoachingStoreTests`, `ProgressTrackerTests`, `CoachingViewModelTests`, `CoachTipRowTests`, plus `SessionAnalysisCornerTests` (SP3 regression). All green.
- [ ] **Step 6: Commit** (`feat(coaching): coaching / briefing / progress screens`).

---

## Manual verification (device / needs the NIM key)

- [ ] Drop a real key into `lapCoachAi/NIMConfig.plist` (gitignored) → tips read natural (source AI); pull the key → tips still show (template).
- [ ] Every number in a tip matches the analysis (grounding gate holds).
- [ ] Pre-session briefing shows last run's tips; progress shows per-corner trends after ≥2 sessions.

## Success criteria (spec §12)

Ranked grounded tips after a run (NIM-phrased or template), every number app-rendered/validated; pre-session briefing; per-corner progress; offline-degrading; provably no ungrounded number; unique snapshot per session.
