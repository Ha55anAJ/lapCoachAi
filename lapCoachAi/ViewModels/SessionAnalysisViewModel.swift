// SessionAnalysisViewModel.swift
// LapCoachAI — orchestrates a finalized session's telemetry into the Session Map screen's
// state: reference lap → sector gates → per-lap sector table → ideal lap → RenderedLap(s).
// Owns the explicit empty states (no trace / unreadable / no analyzable lap). Opens the
// TelemetryReader once; all downstream units are pure (spec §6.2, §9).

import Foundation
import SwiftData
import Combine
import CoreLocation
import simd

@MainActor
final class SessionAnalysisViewModel: ObservableObject {

    enum LoadState: Equatable {
        case loading
        case ready
        case noTelemetry
        case noAnalyzableLap
        case error(String)
    }

    // MARK: - Published surface (bound by SessionMapView / TrackMapView / ReplayController)

    @Published private(set) var state: LoadState = .loading
    @Published private(set) var laps: [LapData] = []
    @Published var selectedLapNumber: Int?
    @Published private(set) var comparisonLapNumber: Int?
    @Published private(set) var renderedLap: RenderedLap?
    @Published private(set) var comparisonRendered: RenderedLap?
    @Published private(set) var sectorTable: [(lap: Int, times: LapSectorTimes)] = []
    @Published private(set) var idealLap: IdealLap?
    @Published private(set) var corners: [Corner] = []
    @Published private(set) var cornerBests: [CornerBest] = []
    @Published private(set) var lapDelta: LapDelta?
    @Published private(set) var cornerDynamics: [CornerDynamics] = []
    @Published private(set) var tractionFit: TractionFit?
    @Published private(set) var couplingConfidence: GConfidence = .ok
    @Published private(set) var referenceDyn: [DynSample] = []

    // MARK: - Inputs

    private let session: LapSession
    private let container: ModelContainer
    private let telemetryDirectory: URL

    // MARK: - Resolved once by load(), reused by select()

    private var gpsByLap: [Int: [GPSSample]] = [:]
    private var sectorGates: (s1: GateLine, s2: GateLine)?
    private var bestLapNumber: Int?

    // Common station axis (reference centerline) + every analyzable lap projected onto it.
    private var centerline: [CLLocationCoordinate2D] = []
    private var cumulative: [Double] = []
    private var gateStations: [Double] = []
    private var projectedByLap: [Int: [AlongTrack.ProjectedFix]] = [:]
    private var motionByLap: [Int: [MotionSample]] = [:]

    init(session: LapSession,
         container: ModelContainer,
         telemetryDirectory: URL = SessionStore.telemetryDirectory()) {
        self.session = session
        self.container = container
        self.telemetryDirectory = telemetryDirectory
    }

    // MARK: - Load

    func load() {
        state = .loading

        // 1. Legacy / in-progress sessions carry no analyzable trace (spec §9).
        guard let fileName = session.telemetryFileName, session.state != "recording" else {
            state = .noTelemetry
            return
        }

        // 2. Open the trace; a missing/torn file surfaces as an error state, never a crash.
        let fileURL = telemetryDirectory.appendingPathComponent(fileName)
        let reader: TelemetryReader
        do {
            reader = try TelemetryReader(fileURL: fileURL)
        } catch {
            state = .error("Telemetry unavailable for this session")
            return
        }

        // 3. Slice each bounded lap's GPS + motion out of the trace.
        var gpsByLap: [Int: [GPSSample]] = [:]
        var motionByLap: [Int: [MotionSample]] = [:]
        for lap in session.lapData {
            guard let s = lap.startT, let e = lap.endT, e >= s else { continue }
            gpsByLap[lap.lapNumber] = reader.gpsSamples(in: s...e)
            motionByLap[lap.lapNumber] = reader.motionSamples(in: s...e)
        }
        // 4. Reference = fastest complete lap; if none, fall back to the WHOLE trace as one segment
        //    so any finalized run with GPS still renders its map / corners / G's — not every real
        //    drive produces a clean start/finish crossing (out-lap + partial, low-speed rejection).
        let reference: LapData
        let analyzable: [LapData]
        if let ref = ReferenceLapSelector.select(laps: session.lapData, gpsByLap: gpsByLap) {
            reference = ref
            analyzable = session.lapData
                .filter { ReferenceLapSelector.select(laps: [$0], gpsByLap: gpsByLap) != nil }
                .sorted { $0.lapNumber < $1.lapNumber }
        } else {
            let all = reader.allGPS()
            guard all.count >= 10, let f = all.first?.t, let l = all.last?.t, l > f else {
                self.gpsByLap = gpsByLap; self.motionByLap = motionByLap
                state = .noAnalyzableLap
                return
            }
            let whole = LapData(lapNumber: 1, lapTime: l - f, maxSpeed: 0, avgSpeed: 0,
                                startT: f, endT: l, isComplete: true, isOutLap: false)
            gpsByLap[whole.lapNumber] = all
            motionByLap[whole.lapNumber] = reader.motionSamples(in: f...l)
            reference = whole
            analyzable = [whole]
        }
        self.gpsByLap = gpsByLap
        self.motionByLap = motionByLap
        bestLapNumber = reference.lapNumber
        laps = analyzable

        // 6. Sector gates from the reference lap: persist via TrackStore when the session
        //    has a track, else derive ephemeral gates for this view only (spec §5.3).
        let referenceGPS = gpsByLap[reference.lapNumber] ?? []
        if let trackId = session.trackId {
            let trackStore = TrackStore(context: container.mainContext)
            trackStore.ensureSectorGates(trackId: trackId, from: referenceGPS)
            sectorGates = trackStore.sectorGates(for: trackId)
        } else {
            sectorGates = SectorGating.sectorGates(referenceLap: referenceGPS)
        }

        // 7. Per-lap sector times + the theoretical ideal lap.
        sectorTable = analyzable.map { (lap: $0.lapNumber, times: sectorTimes(for: $0)) }
        idealLap = IdealLapCalculator.compute(sectorTable)

        // 7b. Common station axis from the reference centerline; project every analyzable lap.
        let refCoords = referenceGPS.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) }
        centerline = PathSmoother.smooth(refCoords)
        cumulative = AlongTrack.cumulativeDistances(centerline)
        projectedByLap = [:]
        for lap in analyzable {
            if let gps = gpsByLap[lap.lapNumber] {
                projectedByLap[lap.lapNumber] = AlongTrack.projectLap(gps, ontoCenterline: centerline, cumulative: cumulative)
            }
        }
        // Gate stations on the common axis (for delta reconciliation), from the sector gate centres.
        gateStations = (sectorGates.map { [$0.s1, $0.s2] } ?? []).map { gate in
            let midLat = (gate.aLat + gate.bLat) / 2, midLon = (gate.aLon + gate.bLon) / 2
            let p = AlongTrack.project(CLLocationCoordinate2D(latitude: midLat, longitude: midLon),
                                       course: gate.expectedBearing, ontoCenterline: centerline,
                                       cumulative: cumulative, nearPrevS: nil)
            return p.s
        }
        // Corners on the reference lap, expressed on the common station.
        let refStations = (projectedByLap[reference.lapNumber] ?? []).map { $0.s }
        corners = CornerDetector.detect(fixes: referenceGPS, stations: refStations)
        cornerBests = CornerOwnBest.compute(corners: corners, projectedByLap: projectedByLap)

        // 7c. IMU vehicle dynamics on the reference lap → per-corner braking + traction (SP3b).
        let refProjected = projectedByLap[reference.lapNumber] ?? []
        let refMotion = motionByLap[reference.lapNumber] ?? []
        if !refMotion.isEmpty {
            let aligned = MotionSlice.align(motion: refMotion, projected: refProjected, gps: referenceGPS)
            let dyn = VehicleDynamics.compute(aligned)
            referenceDyn = dyn
            let coupling = CouplingCheck.evaluate(dyn: dyn, corners: corners,
                                                  apexSpeed: { c in refProjected.min(by: {
                                                      abs($0.s - c.apexS) < abs($1.s - c.apexS) })?.speed })
            couplingConfidence = coupling.confidence
            let confidentDyn = coupling.confidence == .ok
                ? dyn : dyn.map { var d = $0; d.confidence = .low; return d }
            let fit = TractionEnvelope.fit(confidentDyn)
            tractionFit = fit
            let braking = BrakingDetector.detect(dyn: dyn, corners: corners)
            cornerDynamics = CornerDynamicsBuilder.build(corners: corners, dyn: dyn, braking: braking, fit: fit)
        } else {
            referenceDyn = []; tractionFit = nil; cornerDynamics = []; couplingConfidence = .ok
        }

        // 8. Default selection = the reference (session best); render it (+ comparison).
        selectedLapNumber = reference.lapNumber
        rebuildRendered()
        state = .ready
    }

    // MARK: - Selection

    func select(lapNumber: Int) {
        guard laps.contains(where: { $0.lapNumber == lapNumber }) else { return }
        selectedLapNumber = lapNumber
        rebuildRendered()
    }

    // MARK: - Private

    private func sectorTimes(for lap: LapData) -> LapSectorTimes {
        guard let gates = sectorGates,
              let start = lap.startT, let end = lap.endT,
              let gps = gpsByLap[lap.lapNumber] else {
            return LapSectorTimes(s1: nil, s2: nil, s3: nil)
        }
        return SectorTimingEngine.sectorTimes(lap: gps, lapStart: start, lapEnd: end,
                                              s1: gates.s1, s2: gates.s2)
    }

    /// Recompute the comparison rule (spec §9) and rebuild the rendered lap(s).
    /// Comparison = the session best, unless the selected lap *is* the best or it is the
    /// only analyzable lap (best-vs-best is all zeros → disabled).
    private func rebuildRendered() {
        if let selected = selectedLapNumber, let best = bestLapNumber,
           laps.count > 1, selected != best {
            comparisonLapNumber = best
        } else {
            comparisonLapNumber = nil
        }
        renderedLap = selectedLapNumber.flatMap { buildRendered(lapNumber: $0) }
        comparisonRendered = comparisonLapNumber.flatMap { buildRendered(lapNumber: $0) }
        lapDelta = computeLapDelta()
    }

    private func buildRendered(lapNumber: Int) -> RenderedLap? {
        guard let lap = laps.first(where: { $0.lapNumber == lapNumber }),
              let gps = gpsByLap[lapNumber] else { return nil }
        return LapGeometryBuilder.build(lap: lap, gps: gps, sectorGates: sectorGates)
    }

    /// Selected-vs-comparison delta on the common station; nil when comparison is disabled (§5.3, §8).
    private func computeLapDelta() -> LapDelta? {
        guard let sel = selectedLapNumber, let cmp = comparisonLapNumber,
              let analyzedP = projectedByLap[sel], let referenceP = projectedByLap[cmp],
              let analyzedLap = laps.first(where: { $0.lapNumber == sel }),
              let referenceLap = laps.first(where: { $0.lapNumber == cmp }) else { return nil }
        return LapDeltaCalculator.compute(
            analyzed: analyzedP, reference: referenceP,
            analyzedSectors: sectorTimes(for: analyzedLap),
            referenceSectors: sectorTimes(for: referenceLap),
            gateStations: gateStations)
    }

    /// Per-corner deltas for the current selection (empty when no delta). Consumed by the breakdown view.
    func perCornerDeltas() -> [Double] {
        guard let delta = lapDelta else { return [] }
        return LapDeltaCalculator.perCornerDeltas(corners, delta: delta)
    }

    /// Along-track station of the selected lap at a session-time (for the delta head rule).
    func headStation(atSessionTime t: SessionTime) -> Double? {
        guard let sel = selectedLapNumber, let fixes = projectedByLap[sel], let first = fixes.first else { return nil }
        if t <= first.t { return first.s }
        if let last = fixes.last, t >= last.t { return last.s }
        for i in 1..<fixes.count where fixes[i].t >= t {
            let a = fixes[i - 1], b = fixes[i]
            let span = b.t - a.t
            let f = span > 0 ? (t - a.t) / span : 0
            return a.s + (b.s - a.s) * f
        }
        return fixes.last?.s
    }

    /// Session time at an along-track station on the reference lap (for video corner-jump, SP5). Nil unloaded.
    func sessionTime(atStation s: Double) -> SessionTime? {
        guard let ref = bestLapNumber, let fixes = projectedByLap[ref],
              let first = fixes.first, let last = fixes.last else { return nil }
        if s <= first.s { return first.t }
        if s >= last.s { return last.t }
        for i in 1..<fixes.count where fixes[i].s >= s {
            let a = fixes[i - 1], b = fixes[i]
            let span = b.s - a.s
            let f = span > 0 ? (s - a.s) / span : 0
            return a.t + (b.t - a.t) * f
        }
        return last.t
    }
}
