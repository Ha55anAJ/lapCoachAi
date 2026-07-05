# Sub-project 4 — Coaching Loop (Design Spec)

**Status:** Draft for review · **Date:** 2026-07-06 · **Depends on:** SP1–SP3 (recording + track model + GPS/IMU analysis), all complete.

## 1. Thesis

Close the loop: turn the SP3 analysis into **actionable coaching**, remember it, and show whether you're
improving. Three pieces, one build:
- **Tips** — after a run, ranked per-corner advice grounded in the measured analysis ("brake later into
  T3 — you're on the brakes 15 m earlier than your best and leaving 0.4 s there").
- **Pre-session briefing** — before the next run, last session's top tips resurfaced.
- **Progress** — per-corner trends across sessions: are you getting faster where it matters.

**Hybrid, grounded engine.** Deterministic rules mine the SP3 numbers for the real coachable issues; an
**NVIDIA NIM** LLM phrases *only those facts* into a coach's voice. The rules are the source of truth, so
the coaching is exactly as correct as the analysis and **cannot invent numbers or advice**. Offline / NIM
down → deterministic templated tips, so coaching always works.

**This is the first persisted derived data.** SP2/SP3 recompute from the `.lct` on demand; progress
tracking inherently needs history, so SP4 stores a **per-session coaching snapshot** (a new SwiftData
entity, additive migration).

## 2. Goals & non-goals

**Goals (SP4)**
- **`CoachingAnalyzer`** — SP3 outputs → ranked, structured, grounded findings.
- **Hybrid narration** — NIM-phrased natural tips with a deterministic template fallback.
- **Persisted coaching snapshot** per session (per-corner metrics + the tips), enabling briefing + progress.
- **Pre-session briefing** and a **progress/trends** view.

**Non-goals (deferred)**
- In-session live coaching (audio/haptic during the drive) — future; SP4 is pre/post-session.
- Video → SP5.
- A cloud proxy for the API key — client-side for personal use now (§11 security).
- Changing the SP3 analysis — SP4 only consumes it.
- Multi-driver / social comparison — your own data only.

## 3. What SP4 consumes (frozen SP3 interfaces)

From `SessionAnalysisViewModel` (already computed on load, per session):
- `corners: [Corner]` (entryS/apexS/exitS/side/apexRadius?/minSpeed/…).
- `cornerDynamics: [CornerDynamics]` (peakLatG, `braking: Braking?` {onsetS, peakDecelG, brakeDurationS},
  `peakGripUsage: Double?`, `gripLeft: Double?`, `confidence: GConfidence`).
- `cornerBests: [CornerBest]` (bestMinSpeed + source lap, fastestTime + source lap, per corner).
- `lapDelta: LapDelta?` (per-corner deltas via `LapDeltaCalculator.perCornerDeltas`), `sectorTable`,
  `idealLap`, `couplingConfidence`.
- `session: LapSession` (id, trackId?, trackName, date).

## 4. Confirmed design decisions

1. **Grounded hybrid.** The LLM receives only the deterministic findings (numbers + labels) and a strict
   instruction to phrase them without adding facts. The findings — not the LLM — are authoritative.
2. **Always-works degradation.** `CoachNarrator` is a protocol; `NIMCoachNarrator` calls the API and, on
   any failure (offline, timeout, non-200, parse error), falls back to `TemplateCoachNarrator` (pure,
   offline). Coaching is never blocked on the network.
3. **NVIDIA NIM, OpenAI-compatible.** `NIMClient` POSTs chat/completions (bearer key, model, messages) and
   reads `choices[0].message.content`. Config (baseURL, apiKey, model) is injected, never hardcoded.
4. **Confidence-aware.** Findings carry the SP3 confidence: when `couplingConfidence`/corner `confidence`
   is `.low` (unvalidated IMU — not rigidly mounted / banked / too slow), grip/G-based tips are demoted or
   omitted and GPS-grounded tips (braking point, min-speed, time delta) lead. Coaching never presents a
   low-confidence G number as fact.
5. **Persist a snapshot, not the raw analysis.** One `CoachingSession` row per analyzed session holds the
   per-corner metrics + tips — enough for briefing and trends, recomputable if deleted.

## 5. Domain design

### 5.1 Findings (`CoachingAnalyzer`, pure)
- `CoachingFinding { cornerIndex: Int; kind: FindingKind; timeLostS: Double; magnitude: Double;
  evidence: [String: Double]; confidence: GConfidence; priority: Int }`.
- `FindingKind`: `.brakingTooEarly`, `.brakingTooLate`, `.lowMinSpeed`, `.gripUnused`, `.slowExit`,
  `.biggestLoss` (sector/corner). Each rule reads specific SP3 fields:
  - **braking** — this lap's `braking.onsetS` vs the own-best lap's onset for that corner (or vs apexS
    proximity); earlier-than-best with unused grip ⇒ `.brakingTooEarly`.
  - **min-speed** — corner `minSpeed` vs `cornerBests.bestMinSpeed`; deficit ⇒ `.lowMinSpeed`.
  - **grip** — `cornerDynamics.gripLeft` above a threshold **and** `confidence == .ok` ⇒ `.gripUnused`.
  - **time** — per-corner delta from `perCornerDeltas`; largest ⇒ `.biggestLoss`.
- `analyze(corners:cornerDynamics:cornerBests:perCornerDeltas:couplingConfidence:) -> [CoachingFinding]`,
  ranked by `timeLostS` desc, top-N kept. Pure, deterministic, fully unit-tested.

### 5.2 Narration (`CoachNarrator` protocol)
- `func narrate(_ findings: [CoachingFinding], context: CoachContext) async -> [CoachTip]`
  where `CoachTip { cornerIndex: Int?; title: String; detail: String; source: .ai/.template }`.
- **`TemplateCoachNarrator`** (pure): one deterministic template per `FindingKind`, filled from evidence.
  Offline, unit-tested, the always-available floor.
- **`NIMCoachNarrator`** (holds a `NIMClient`): builds a system prompt (persona + "use ONLY these facts,
  invent nothing, be concise, prioritize by time lost") + a user message serializing the findings; calls
  the client; parses tips; **on any throw → returns `TemplateCoachNarrator`'s output** (marked `.template`).

### 5.3 NIM client (`NIMClient` protocol + `NvidiaNIMClient`)
- `func complete(system: String, user: String) async throws -> String`.
- `NvidiaNIMClient(config: NIMConfig, session: URLSession = .shared)` POSTs `POST {baseURL}/chat/completions`
  with `Authorization: Bearer {apiKey}`, body `{model, messages:[{role,content}…], temperature, max_tokens}`,
  parses `choices[0].message.content`. Injectable `URLSession` (mock via `URLProtocol`) for tests.
- `NIMConfig { baseURL: String; apiKey: String; model: String }` loaded from a **gitignored** source
  (§9); absent config ⇒ narration uses the template path (no network attempt).

### 5.4 Persistence (`CoachingSession`, SwiftData — new)
- `@Model CoachingSession { id: UUID; sessionId: UUID; trackId: UUID?; date: Date; userId: String?;
  tipsJSON: String; cornerMetricsJSON: String }`. The two JSON blobs are Codable snapshots
  (`[CoachTip]` and `[CornerMetric]` where `CornerMetric { cornerIndex, minSpeed, throughTimeS, gripUsage?,
  timeDeltaS, apexRadius? }`). Additive V2→V3 migration (defaulted fields).
- `CoachingStore` (uses the model context): `save(...)`, `latest(forTrack:)`, `history(forTrack:)`.

### 5.5 Progress (`ProgressTracker`, pure)
- `trends(_ sessions: [CoachingSnapshot]) -> [CornerTrend]` where `CornerTrend { cornerIndex; metric;
  values: [(date, Double)]; improving: Bool; deltaOverSpan: Double }`. Pure over decoded snapshots — per
  corner, the series of min-speed / through-time / time-delta across sessions, and whether it's improving.

### 5.6 Orchestration (`CoachingViewModel`, @MainActor)
- Given a session's SP3 analysis (from `SessionAnalysisViewModel`), `generate()` runs `CoachingAnalyzer`
  → `CoachNarrator` (NIM or template) → publishes `tips`, persists a `CoachingSession` snapshot.
- `briefing(forTrack:)` → last session's top tips. `progress(forTrack:)` → `ProgressTracker` over history.

## 6. Component decomposition

| Unit | Kind | Responsibility |
|---|---|---|
| `CoachingAnalyzer` | pure | SP3 outputs → ranked grounded findings |
| `TemplateCoachNarrator` | pure | findings → deterministic templated tips (offline floor) |
| `NIMClient` / `NvidiaNIMClient` | networking | OpenAI-compatible NIM chat call (injectable session) |
| `NIMCoachNarrator` | async | NIM-phrased tips, falls back to template on any failure |
| `CoachingSession` + `CoachingStore` | SwiftData | persisted per-session snapshot; latest/history queries |
| `ProgressTracker` | pure | per-corner trends across sessions |
| `CoachingViewModel` | @MainActor | analyze → narrate → persist; briefing + progress |
| `CoachingView` / `PreSessionBriefingView` / `ProgressView` | SwiftUI | post-session tips, briefing card, trends |

Pure units (`CoachingAnalyzer`, `TemplateCoachNarrator`, `ProgressTracker`) and the client parsing are
fully unit-testable; `NIMClient` via a mocked `URLProtocol`; the view model via in-memory `ModelContainer`.

## 7. Data flow

- **Post-session:** Session Map / detail already loads SP3 analysis → `CoachingViewModel.generate()` →
  findings → tips (NIM→template fallback) → `CoachingView` + persisted `CoachingSession`.
- **Pre-session:** Record screen → `CoachingStore.latest(forTrack:)` → `PreSessionBriefingView` card.
- **Progress:** `ProgressView` → `CoachingStore.history(forTrack:)` → `ProgressTracker` → trend charts.

## 8. Error handling & edge cases

- **No analysis / no corners:** no coaching (empty state); briefing/progress simply absent.
- **NIM unavailable / offline / timeout / bad response:** template fallback; tips still show, marked as
  such. No error surfaced beyond a subtle "offline tips" note.
- **Missing/absent NIM config:** template path only (no network attempt).
- **First session (no history):** no briefing, no trends — friendly empty states.
- **Low-confidence IMU (SP3 coupling flagged):** grip/G tips demoted/omitted; GPS-grounded tips lead; a
  note that G-based coaching needs a validated (rigid-mount, higher-pace) run.
- **Whole-trace fallback session (no clean laps):** corner tips still generate; lap-vs-lap tips are absent
  (no comparison lap) — coaching focuses on per-corner min-speed/grip/braking, not delta.
- **LLM tries to add numbers:** the prompt forbids it and tips render from the finding's own evidence
  fields where a number is shown, so a hallucinated figure can't reach a quantitative field.

## 9. Data & persistence / config

- **New SwiftData entity `CoachingSession`** (additive migration). It is the only persisted derived data;
  deletable/rebuildable from the `.lct` + re-analysis.
- **NIM config is never committed.** `NIMConfig` loads from a **gitignored** `NIMConfig.plist` (or an
  xcconfig/Secrets file added to `.gitignore`); a committed `NIMConfig.example.plist` documents the keys.
  Absent config = template-only. The real key is provided at build time (§11).

## 10. Testing strategy

- **Pure units:** `CoachingAnalyzer` (synthetic SP3 outputs → expected findings + ranking, incl.
  confidence demotion), `TemplateCoachNarrator` (finding → expected text), `ProgressTracker` (synthetic
  multi-session history → expected trend/improving flags).
- **`NvidiaNIMClient`:** a mocked `URLProtocol` returns a canned OpenAI-shaped JSON → asserts request shape
  (bearer, model, messages) and parsed content; an error/non-200 → throws (and `NIMCoachNarrator` falls
  back to template — a dedicated test).
- **`CoachingViewModel`:** in-memory `ModelContainer` — generate persists a `CoachingSession`, latest/history
  round-trip, briefing + progress compute.
- **Views:** device/visual (manual checklist); the pure series/tip builders are unit-tested, screens are a
  build gate.

## 11. Risks & open choices

- **API-key security:** a key embedded in a mobile app is extractable. Acceptable for personal use, kept
  **gitignored**; a Firebase-function proxy is the ship-time fix (deferred). **The key/endpoint/model are
  needed only for the `NvidiaNIMClient` task — requested from the user then.**
- **Grounding discipline:** the LLM must not introduce numbers. Mitigated by facts-only prompting +
  rendering quantitative fields from the finding evidence, not free LLM text; a template fallback bounds
  the worst case.
- **Coaching quality vs analysis validation:** tips are only as good as the SP3 analysis, which is not yet
  validated on a clean high-pace lap. Because tips are grounded in the findings, they improve as the
  analysis is validated; low-confidence spans are demoted (§4.4).
- **Migration:** first persisted entity — verify the V2→V3 lightweight migration on real pre-upgrade data
  before ship (shared caveat with SP1).

## 12. Success criteria

- After a run, a **Coaching** screen shows ranked, grounded per-corner tips — natural via NIM when
  configured/online, deterministic templates otherwise — every number traceable to the analysis.
- A **pre-session briefing** surfaces last session's top tips for the track.
- A **progress** view shows per-corner trends across sessions (improving / not).
- Coaching **degrades to offline templates** with no loss of availability, **never invents** a number, and
  **demotes low-confidence** (unvalidated IMU) advice.
- The persisted `CoachingSession` round-trips and drives briefing + progress; nothing external, nothing
  prescribed beyond the driver's own measured data.
