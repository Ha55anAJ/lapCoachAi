// TrackStore.swift
// LapCoachAI - Track & start/finish gate storage: sample seeding, gate lookup, drive-through calibration.

import Foundation
import SwiftData

@MainActor
final class TrackStore {
    private let context: ModelContext

    init(context: ModelContext) {
        self.context = context
    }

    // MARK: - Sample seeding

    private struct SampleSeed {
        let name: String
        let lat: Double
        let lon: Double
    }

    private static let sampleSeeds: [SampleSeed] = [
        SampleSeed(name: "ProKart Karachi", lat: 24.9261, lon: 67.0928),
        SampleSeed(name: "Dubai Kartdrome", lat: 25.0502, lon: 55.2416),
        SampleSeed(name: "Bahrain Karting Circuit", lat: 26.0325, lon: 50.5106),
        SampleSeed(name: "Test Track (Current Location)", lat: 37.3352, lon: -122.0096)
    ]

    /// Longitudinal half-extent (~10 m) of the provisional placeholder line; irrelevant while `needsCalibration == true`.
    private static let placeholderHalfWidthDegrees = 0.00009

    /// Seeds the four sample tracks with provisional, uncalibrated start/finish gates. No-op if any track already exists.
    func seedSampleTracksIfNeeded() {
        guard allTracks().isEmpty else { return }
        for seed in Self.sampleSeeds {
            let track = TrackModel(name: seed.name,
                                   legacyStartLat: seed.lat,
                                   legacyStartLon: seed.lon)
            let gate = TrackGate(kind: 0,
                                 orderIndex: 0,
                                 aLat: seed.lat,
                                 aLon: seed.lon - Self.placeholderHalfWidthDegrees,
                                 bLat: seed.lat,
                                 bLon: seed.lon + Self.placeholderHalfWidthDegrees,
                                 expectedBearing: 0,
                                 needsCalibration: true)
            track.gates.append(gate)   // cascade relationship inserts the gate with the track
            context.insert(track)
        }
        do { try context.save() } catch { print("TrackStore: seed save failed - \(error)") }
    }

    // MARK: - Free-ride (ad-hoc) tracks

    /// Creates a fresh ad-hoc "Free Ride" track: a placeholder, uncalibrated start/finish gate that
    /// `RecordingCoordinator.tryCalibrate` re-anchors at the rider's real position + heading on the first
    /// moving fix. No preset location — every free ride plants its own start/finish line. Returns the track.
    @discardableResult
    func createFreeRideTrack(name: String = "Free Ride") -> TrackModel {
        let track = TrackModel(name: name)
        let gate = TrackGate(kind: 0, orderIndex: 0,
                             aLat: 0, aLon: -Self.placeholderHalfWidthDegrees,
                             bLat: 0, bLon: Self.placeholderHalfWidthDegrees,
                             expectedBearing: 0, needsCalibration: true)
        track.gates.append(gate)   // cascade relationship inserts the gate with the track
        context.insert(track)
        do { try context.save() } catch { print("TrackStore: free-ride create failed - \(error)") }
        return track
    }

    /// Removes the old hardcoded sample tracks (previous scaffolding — "ProKart Karachi", the Apple-Park
    /// "Test Track (Current Location)", etc.) if present, so the picker isn't polluted with places the rider
    /// never chose. Idempotent; cascades to each track's gates. Name-matched, so real recorded tracks stay.
    func removeLegacySampleTracks() {
        let legacyNames = Set(Self.sampleSeeds.map(\.name))
        let stale = allTracks().filter { legacyNames.contains($0.name) }
        guard !stale.isEmpty else { return }
        for track in stale { context.delete(track) }
        do { try context.save() } catch { print("TrackStore: legacy cleanup failed - \(error)") }
    }

    // MARK: - Queries

    func allTracks() -> [TrackModel] {
        (try? context.fetch(FetchDescriptor<TrackModel>())) ?? []
    }

    private func track(with id: UUID) -> TrackModel? {
        allTracks().first { $0.id == id }
    }

    /// The calibrated start/finish line, or `nil` while the gate still needs a clean drive-through.
    func startFinishGate(for trackId: UUID) -> GateLine? {
        guard let track = track(with: trackId),
              let gate = track.gates.first(where: { $0.kind == 0 }),
              gate.needsCalibration == false else { return nil }
        return GateLine(aLat: gate.aLat, aLon: gate.aLon,
                        bLat: gate.bLat, bLon: gate.bLon,
                        expectedBearing: gate.expectedBearing)
    }

    // MARK: - Calibration

    /// Writes the real start/finish line from a clean drive-through: a `width`-metre gate centred on the
    /// crossing point and perpendicular to `courseDegrees` (via the shared `GateGeometry.gateEndpoints`,
    /// R = 6_371_000 — the same projection the crossing engine uses), and clears the calibration flag.
    func calibrateStartFinish(trackId: UUID,
                              crossingLat: Double,
                              crossingLon: Double,
                              courseDegrees: Double,
                              width: Double) {
        guard let track = track(with: trackId),
              let gate = track.gates.first(where: { $0.kind == 0 }) else { return }
        let ends = GateGeometry.gateEndpoints(centerLat: crossingLat,
                                              centerLon: crossingLon,
                                              courseDegrees: courseDegrees,
                                              width: width)
        gate.aLat = ends.aLat
        gate.aLon = ends.aLon
        gate.bLat = ends.bLat
        gate.bLon = ends.bLon
        gate.expectedBearing = courseDegrees
        gate.needsCalibration = false
        do { try context.save() } catch { print("TrackStore: calibrate save failed - \(error)") }
    }
}

// MARK: - Sector gates (SP2)

extension TrackStore {

    /// The two persisted sector-boundary lines for a track — `kind == 1` gates at `orderIndex` 1
    /// (sector-1 boundary → `s1`) and 2 (sector-2 boundary → `s2`). Returns `nil` unless both are present,
    /// so callers can fall back to ephemeral gates derived from the reference lap.
    func sectorGates(for trackId: UUID) -> (s1: GateLine, s2: GateLine)? {
        guard let track = track(with: trackId) else { return nil }
        let sectors = track.gates.filter { $0.kind == 1 }
        guard let a = sectors.first(where: { $0.orderIndex == 1 }),
              let b = sectors.first(where: { $0.orderIndex == 2 }) else { return nil }
        return (GateLine(aLat: a.aLat, aLon: a.aLon, bLat: a.bLat, bLon: a.bLon, expectedBearing: a.expectedBearing),
                GateLine(aLat: b.aLat, aLon: b.aLon, bLat: b.bLat, bLon: b.bLon, expectedBearing: b.expectedBearing))
    }

    /// Derives sector gates from `referenceLap` via `SectorGating` and persists them as two `kind == 1`
    /// `TrackGate` rows (orderIndex 1 and 2) on the track. No-op if the track is unknown, sector gates already
    /// exist (idempotent), or the reference geometry is degenerate (`SectorGating` returns `nil`). Persistence
    /// is a consistency optimization, never a prerequisite for the visualization.
    func ensureSectorGates(trackId: UUID, from referenceLap: [GPSSample]) {
        guard let track = track(with: trackId) else { return }
        guard !track.gates.contains(where: { $0.kind == 1 }) else { return }
        guard let gates = SectorGating.sectorGates(referenceLap: referenceLap) else { return }

        let s1 = TrackGate(kind: 1, orderIndex: 1,
                           aLat: gates.s1.aLat, aLon: gates.s1.aLon,
                           bLat: gates.s1.bLat, bLon: gates.s1.bLon,
                           expectedBearing: gates.s1.expectedBearing,
                           needsCalibration: false)
        let s2 = TrackGate(kind: 1, orderIndex: 2,
                           aLat: gates.s2.aLat, aLon: gates.s2.aLon,
                           bLat: gates.s2.bLat, bLon: gates.s2.bLon,
                           expectedBearing: gates.s2.expectedBearing,
                           needsCalibration: false)
        track.gates.append(s1)   // cascade relationship inserts each gate with the track
        track.gates.append(s2)
        do { try context.save() } catch { print("TrackStore: ensureSectorGates save failed - \(error)") }
    }
}
