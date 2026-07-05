# Sub-project 4 — Coaching Loop (Design Spec)

**Status:** Draft (adversarially reviewed) · **Date:** 2026-07-06 · **Depends on:** SP1–SP3, all complete.

## 1. Thesis

Close the loop: turn the SP3 analysis into **actionable coaching**, remember it, and show whether you're
improving. Three pieces, one build:
- **Tips** — after a run, ranked per-corner advice grounded in the measured analysis.
- **Pre-session briefing** — before the next run, last session's top tips resurfaced.
- **Progress** — per-corner trends across sessions.

**Hybrid, *enforced-grounded* engine.** Deterministic rules mine the SP3 numbers for the coachable issues.
Every **number the user sees is rendered by the app from the finding's own evidence** — never by the LLM.
The **NVIDIA NIM** LLM supplies only the natural-language *phrasing*, and each phrasing is **validated**
(§5.2): any tip whose text contains a numeral not present in that finding's evidence is discarded in favour
of the deterministic template. So "the coaching never invents a number" is a checked invariant, not a hope.
Offline / NIM down → deterministic templated tips; coaching always works.

**First persisted derived data.** SP2/SP3 recompute from the `.lct` on demand; progress needs history, so
SP4 stores one **coaching snapshot per session** — a new SwiftData entity registered into the existing
(unversioned) schema as an automatic additive lightweight migration (§9).

## 2. Goals & non-goals

**Goals (SP4)**
- **`CoachingAnalyzer`** — SP3 outputs → ranked, structured, grounded findings.
- **Enforced-grounded hybrid narration** — app-rendered numbers + NIM phrasing + a numeral-validation gate
  + deterministic template fallback.
- **Persisted coaching snapshot** per session (unique by session), enabling briefing + progress.
- **Pre-session briefing** and a **progress/trends** view.

**Non-goals (deferred)**
- In-session live coaching (audio/haptic during the drive) — future; SP4 is pre/post-session only.
- Video → SP5.
- A cloud proxy for the API key — client-side for personal use now (§11).
- Changing the SP3 analysis — SP4 only consumes it.
- Multi-driver / social comparison — your own data only.

## 3. What SP4 consumes (frozen SP3 interfaces — verified present)

From `SessionAnalysisViewModel` (computed on `load()`), verified against source:
- `corners: [Corner]` — `entryS/apexS/exitS/side/apexRadius: Double?/minSpeed/radiusConfidence:
  RadiusConfidence/resolution`. **Note:** `Corner` has **no** `GConfidence` — the IMU confidence lives on
  `CornerDynamics` (below), not on `Corner`.
- `cornerDynamics: [CornerDynamics]` — `cornerIndex, peakLatG, apexLatG, entryLonG: Double?,
  braking: Braking?, peakGripUsage: Double?, gripLeft: Double?, confidence: GConfidence`.
  `Braking { cornerIndex, onsetS, peakDecelG, peakDecelS, brakeDurationS, confidence }`.
- `cornerBests: [CornerBest]` — `cornerIndex, bestMinSpeed: Double, bestMinSpeedLap, fastestTime: Double?,
  fastestTimeLap`.
- `lapDelta: LapDelta?` and `perCornerDeltas() -> [Double]` (aligned to `corners` order).
- `couplingConfidence: GConfidence` (`.ok`/`.low`); `sectorTable`, `idealLap`.
- `session: LapSession` — `id: UUID, trackId: UUID?, trackName, date, userId: String?`.

## 4. Confirmed design decisions

1. **App renders numbers; LLM renders words.** A tip's quantitative content (corner, time lost, the
   metric) is composed by the app from `finding.evidence`. The LLM receives the findings and returns only a
   short coaching *sentence* per finding. Numbers in the sentence are validated against the evidence (§5.2).
2. **Always-works degradation.** `CoachNarrator` is a protocol; `NIMCoachNarrator` calls NIM and, on **any**
   failure (offline, timeout, non-200, parse error, empty/refusal response, or a phrasing that fails
   validation), falls back **per tip** to `TemplateCoachNarrator` (pure, offline). Coaching never blocks on
   the network.
3. **NVIDIA NIM, OpenAI-compatible.** `NIMClient` POSTs chat/completions (bearer key, model, messages,
   short request timeout ~8–10 s) and reads `choices[0].message.content`. Config is injected, never
   hardcoded; the key is never committed (§9).
4. **Confidence-aware.** Findings carry SP3 confidence read from `cornerDynamics[i].confidence` /
   `couplingConfidence` (**not** `Corner`, which has no such field). When `.low` (unvalidated IMU — not
   rigidly mounted / banked / too slow), grip/G findings are omitted and GPS-grounded findings (braking
   point, min-speed, time delta) lead. A low-confidence corner already has `gripLeft == nil`, so there is no
   grip number to leak.
5. **Persist a unique snapshot.** One `CoachingSession` per analyzed session, **unique by `sessionId`**
   (re-analysis upserts, never duplicates), holding the per-corner metrics + tips.

## 5. Domain design

### 5.1 Findings (`CoachingAnalyzer`, pure)
- `CoachingFinding { cornerIndex: Int; kind: FindingKind; timeLostS: Double; evidence: [Evidence];
  confidence: GConfidence; priority: Int }`, where `Evidence { label: String; value: Double; unit: String }`
  is the **only** source of displayed numbers.
- `FindingKind`: `.brakingTooEarly`, `.brakingTooLate`, `.lowMinSpeed`, `.gripUnused`, `.slowExit`,
  `.biggestLoss`. Rules read specific SP3 fields:
  - **min-speed** — `corner.minSpeed` vs `cornerBests.bestMinSpeed`; deficit ⇒ `.lowMinSpeed`.
  - **grip** — `cornerDynamics.gripLeft` above a threshold **and** `confidence == .ok` ⇒ `.gripUnused`.
  - **time** — `perCornerDeltas()`; largest positive ⇒ `.biggestLoss`.
  - **braking** — this session's `braking.onsetS` vs the own-best lap's onset for that corner (when a
    comparison lap exists) ⇒ `.brakingTooEarly/Late`.
- `analyze(...) -> [CoachingFinding]`, ranked by `timeLostS` desc, top-N. Pure, deterministic, unit-tested.
- **Single-lap / whole-trace sessions** (no comparison lap): `bestMinSpeed` equals this lap's own min-speed
  (deficit 0) and there is no own-best braking onset, so the min-speed and braking rules produce nothing;
  only the absolute grip rule can fire, and only when `confidence == .ok`. So such a session may yield **few
  or zero** findings — an expected empty/near-empty state, not an error (§8).

### 5.2 Narration (`CoachNarrator` protocol) + the grounding gate
- `func narrate(_ findings: [CoachingFinding], context: CoachContext) async -> [CoachTip]`,
  `CoachTip { cornerIndex: Int?; kind: FindingKind; headline: String; phrasing: String; source: .ai/.template }`.
  **`headline` is always app-composed from `evidence`** (e.g. "Turn 3 · +0.4 s · 18% grip unused"); the
  LLM never writes it.
- **`TemplateCoachNarrator`** (pure): one deterministic template per `FindingKind`, `phrasing` filled from
  evidence. Offline, unit-tested — the always-available floor and the validation fallback.
- **`NIMCoachNarrator`** (holds a `NIMClient`): system prompt = persona + "write one short coaching
  sentence per finding using ONLY the given facts; do not state any number." Sends the findings, parses one
  `phrasing` per finding. **Grounding gate:** for each returned phrasing, if it contains a numeral **not**
  present in that finding's evidence values (stringified, tolerant of rounding/units), OR the response is
  empty/refuses/returns the wrong count, that tip's `phrasing` is **replaced by the template's** (marked
  `.template`). Result: no unvalidated number and no missing tip can reach the user.

### 5.3 NIM client (`NIMClient` protocol + `NvidiaNIMClient`)
- `func complete(system: String, user: String) async throws -> String`.
- `NvidiaNIMClient(config: NIMConfig, session: URLSession)` POSTs `{baseURL}/chat/completions` with
  `Authorization: Bearer {apiKey}`, body `{model, messages, temperature, max_tokens}`,
  `timeoutIntervalForRequest ≈ 8 s`; parses `choices[0].message.content`; throws on non-200 / decode fail.
  Injectable `URLSession` (mock via `URLProtocol`) for tests.
- `NIMConfig { baseURL: String; apiKey: String; model: String }` loaded from a **gitignored**
  `NIMConfig.plist`; **absent config ⇒ no network attempt, template path only.**

### 5.4 Persistence (`CoachingSession`, SwiftData — new)
- `@Model CoachingSession { @Attribute(.unique) var sessionId: UUID; var id: UUID; var trackId: UUID?;
  var date: Date; var userId: String?; var tipsJSON: String; var cornerMetricsJSON: String }`. Uniqueness on
  `sessionId` makes `save` an **upsert** (fetch-by-sessionId → update, else insert) so re-analysis never
  duplicates. The two JSON blobs are Codable snapshots of `[CoachTip]` and `[CornerMetric]`
  (`CornerMetric { cornerIndex, minSpeed, throughTimeS, gripUsage: Double?, timeDeltaS, apexRadius: Double? }`).
  **Blob-versioning:** `CoachTip`/`CornerMetric` use defaulted-optional fields and a `schemaTag: Int` so old
  blobs still decode after shape changes (they sit outside SwiftData migration).
- `CoachingStore` (model context): `upsert(...)`, `latest(forTrack:userId:)`, `history(forTrack:userId:)` —
  **all predicates filter by `userId`** (mirrors `LapSession` queries) so a shared device doesn't bleed
  coaching across Firebase accounts.
- **Registration:** `CoachingSession.self` must be added to the `Schema([...])` array in **both**
  `Persistence.swift` (the `shared` container ~line 15 **and** the `preview` container ~line 66) and to any
  in-memory test container. The existing schema is unversioned, so this is an automatic additive lightweight
  migration — no `VersionedSchema` needed. (Caveat: `Persistence.swift`'s catch block rebuilds a fresh empty
  store on migration failure, which would wipe coaching history; additive migration should not trip it, but
  verify on real pre-upgrade data before ship.)

### 5.5 Progress (`ProgressTracker`, pure)
- `CoachingSnapshot { date: Date; corners: [CornerMetric] }` — the decoded view of a `CoachingSession`
  (decode `cornerMetricsJSON`).
- `trends(_ snapshots: [CoachingSnapshot]) -> [CornerTrend]`,
  `CornerTrend { cornerIndex; metric; values: [(Date, Double)]; improving: Bool; deltaOverSpan: Double }`.
  Pure — per corner, the series of min-speed / through-time / time-delta across sessions and whether it's
  improving. (Reads every snapshot in memory — fine at personal scale; the blob choice forecloses indexed
  per-corner queries, acceptable here.)

### 5.6 Orchestration (`CoachingViewModel`, @MainActor)
- `generate(from analysis:)` runs `CoachingAnalyzer` on a session's SP3 outputs → `CoachNarrator` (NIM or
  template) → publishes `tips`, upserts a `CoachingSession`.
- `briefing(forTrack:userId:)` → last session's top tips. `progress(forTrack:userId:)` →
  `ProgressTracker` over decoded history.

## 6. Component decomposition

| Unit | Kind | Responsibility |
|---|---|---|
| `CoachingAnalyzer` | pure | SP3 outputs → ranked grounded findings (with evidence) |
| `TemplateCoachNarrator` | pure | findings → deterministic templated phrasings (offline floor + validation fallback) |
| `NIMClient` / `NvidiaNIMClient` | networking | OpenAI-compatible NIM call (injectable session, short timeout) |
| `NIMCoachNarrator` | async | NIM phrasings + numeral-validation gate + per-tip template fallback |
| `CoachingSession` + `CoachingStore` | SwiftData | unique per-session snapshot; userId-scoped latest/history |
| `ProgressTracker` | pure | per-corner trends across decoded snapshots |
| `CoachingViewModel` | @MainActor | analyze → narrate → upsert; briefing + progress |
| `CoachingView` / `PreSessionBriefingView` / `ProgressView` | SwiftUI | post-session tips, briefing card, trends |

Pure units + the client parsing + the validation gate are fully unit-testable; `NvidiaNIMClient` via a
mocked `URLProtocol`; the view model via in-memory `ModelContainer`.

## 7. Data flow

- **Post-session:** SP3 analysis ready → `CoachingViewModel.generate(from:)` → findings → app headlines +
  NIM phrasings (validated, else template) → `CoachingView` + upserted `CoachingSession`.
- **Pre-session:** Record screen → `CoachingStore.latest(forTrack:userId:)` → `PreSessionBriefingView`.
- **Progress:** `ProgressView` → `CoachingStore.history(forTrack:userId:)` → decode → `ProgressTracker`.

## 8. Error handling & edge cases

- **No analysis / no corners / no findings:** empty state ("no coachable issues this run"), not a broken tip.
- **Single-lap / whole-trace fallback session:** few or zero findings by construction (§5.1) — show the
  empty state, never a degenerate "your best is you" tip.
- **NIM unavailable / offline / timeout / non-200 / empty / refusal / wrong count / failed validation:**
  per-tip template fallback; tips still show, marked `.template`, with a subtle "offline tips" note.
- **Missing NIM config:** template path only, no network attempt.
- **First session (no history):** no briefing, no trends — friendly empty states.
- **Low-confidence IMU (coupling flagged):** grip/G findings omitted; GPS-grounded findings lead; a note
  that G-based coaching needs a validated (rigid-mount, higher-pace) run.
- **Re-analyzing a session:** upsert by `sessionId` — updates the one row, never duplicates.
- **Shared device / second account:** `userId`-scoped queries keep coaching per user.

## 9. Data & persistence / config

- **New `CoachingSession`** — the only persisted derived data; unique by `sessionId`; registered in both
  `Persistence.swift` schema arrays (§5.4); additive lightweight migration.
- **NIM key is never committed.** There is currently **no repo `.gitignore`**, and `GoogleService-Info.plist`
  is already committed — so the `NvidiaNIMClient` task's **first step** is: create a repo-root `.gitignore`,
  add `NIMConfig.plist`, and **verify `git check-ignore NIMConfig.plist` succeeds before any key is
  written**. Only `NIMConfig.example.plist` (documenting the keys, no secret) is committed. Absent config =
  template-only.

## 10. Testing strategy

- **Pure units:** `CoachingAnalyzer` (synthetic SP3 outputs → expected findings, ranking, confidence
  demotion, and the single-lap near-empty case); `TemplateCoachNarrator` (finding → expected phrasing);
  **the grounding gate** (a phrasing with an ungrounded numeral → replaced by template; a clean phrasing →
  kept); `ProgressTracker` (synthetic multi-session snapshots → expected trends/improving).
- **`NvidiaNIMClient`:** mocked `URLProtocol` — canned OpenAI-shaped JSON parses; request carries bearer +
  model + messages; non-200/decode-fail throws (and `NIMCoachNarrator` falls back — a dedicated test).
- **`CoachingViewModel` / `CoachingStore`:** in-memory `ModelContainer` — generate upserts once, a second
  generate updates (no duplicate row), `latest`/`history` round-trip and are userId-scoped, briefing +
  progress compute.
- **Views:** device/visual (manual checklist); pure builders unit-tested, screens are a build gate.

## 11. Risks & open choices

- **API-key security:** a key embedded in a mobile app is extractable. Acceptable for personal use, kept
  gitignored (enforced per §9); a Firebase-function proxy is the ship-time fix (deferred). **The
  key/endpoint/model are needed only for the `NvidiaNIMClient` task — requested from the user then.**
- **Grounding discipline:** enforced by app-rendered numbers + the numeral-validation gate + template
  fallback (§5.2) — not by trusting the prompt alone.
- **Coaching quality vs analysis validation:** tips are only as good as the SP3 analysis, not yet validated
  on a clean high-pace lap; grounded findings improve as the analysis is validated, low-confidence spans are
  demoted.
- **Migration:** first persisted derived entity; additive lightweight migration, but verify on real
  pre-upgrade data before ship (the catch block wipes the store on failure).

## 12. Success criteria

- After a run, a **Coaching** screen shows ranked per-corner tips — natural via NIM when configured/online,
  deterministic templates otherwise — with **every displayed number traceable to the analysis** (app-rendered
  headline; validated phrasing).
- A **pre-session briefing** surfaces last session's top tips for the track (userId-scoped).
- A **progress** view shows per-corner trends across sessions.
- Coaching **degrades to offline templates** with no loss of availability, **provably never shows an
  ungrounded number** (validation gate), **demotes low-confidence** IMU advice, and **upserts** one snapshot
  per session (no duplicates).
