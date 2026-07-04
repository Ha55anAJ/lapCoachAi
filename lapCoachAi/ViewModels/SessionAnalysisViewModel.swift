// SessionAnalysisViewModel.swift
// LapCoachAI — orchestrates a finalized session's telemetry into the Session Map screen's
// state: reference lap → sector gates → per-lap sector table → ideal lap → RenderedLap(s).
// Owns the explicit empty states (no trace / unreadable / no analyzable lap). Opens the
// TelemetryReader once; all downstream units are pure (spec §6.2, §9).

import Foundation
import SwiftData
import Combine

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

    // MARK: - Inputs

    private let session: LapSession
    private let container: ModelContainer
    private let telemetryDirectory: URL

    // MARK: - Resolved once by load(), reused by select()

    private var gpsByLap: [Int: [GPSSample]] = [:]
    private var sectorGates: (s1: GateLine, s2: GateLine)?
    private var bestLapNumber: Int?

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

        // 3. Slice each bounded lap's GPS out of the trace.
        var gpsByLap: [Int: [GPSSample]] = [:]
        for lap in session.lapData {
            guard let s = lap.startT, let e = lap.endT, e >= s else { continue }
            gpsByLap[lap.lapNumber] = reader.gpsSamples(in: s...e)
        }
        self.gpsByLap = gpsByLap

        // 4. Fastest analyzable lap = reference; none → explicit empty state.
        guard let reference = ReferenceLapSelector.select(laps: session.lapData, gpsByLap: gpsByLap) else {
            state = .noAnalyzableLap
            return
        }
        bestLapNumber = reference.lapNumber

        // 5. The analyzable laps, sorted. Reuse the selector as the single definition of
        //    "analyzable": a lap qualifies iff select([lap], …) accepts it.
        let analyzable = session.lapData
            .filter { ReferenceLapSelector.select(laps: [$0], gpsByLap: gpsByLap) != nil }
            .sorted { $0.lapNumber < $1.lapNumber }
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
    }

    private func buildRendered(lapNumber: Int) -> RenderedLap? {
        guard let lap = laps.first(where: { $0.lapNumber == lapNumber }),
              let gps = gpsByLap[lapNumber] else { return nil }
        return LapGeometryBuilder.build(lap: lap, gps: gps, sectorGates: sectorGates)
    }
}
